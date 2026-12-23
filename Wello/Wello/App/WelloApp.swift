import SwiftUI
import SwiftData
import UserNotifications
import WelloKit
import OSLog

@main
struct WelloApp: App {
    /// Conteneur SwiftData pour les 3 modèles.
    let container: ModelContainer
    @State private var store: HydrationStore
    @State private var entitlements: EntitlementStore
    @State private var drinks: DrinkCatalog
    @State private var theme: ThemeStore
    /// Crashs/blocages livrés par MetricKit au lancement suivant, conservés localement.
    @State private var diagnostics = DiagnosticService()
    /// Arbitre de la demande d'avis App Store (sollicitée sur un objectif atteint, jamais à l'ouverture).
    @State private var avis = ReviewPrompter()
    /// Délégué des notifications, retenu ici (la propriété `delegate` du centre est faible).
    private let notifDelegate: NotificationCoordinator

    init() {
        let container = WelloShared.partagé
        self.container = container
        // Services réels injectés dans l'orchestrateur.
        let entitlements = EntitlementStore(store: StoreKitService())
        let watchSync = WatchConnectivityService()
        let store = HydrationStore(
            modelContext: container.mainContext,
            healthKit: HealthKitService(),
            weather: WeatherService(),
            location: LocationService(),
            notifications: NotificationService(),
            watchSync: watchSync,
            rappelsAdaptatifsDébloqués: { entitlements.isUnlocked(.adaptiveReminders) }
        )
        // Prises saisies au poignet : ingérées par le store (sur le MainActor).
        watchSync.onPriseDistante = { [store] prise in
            Task { @MainActor in await store.enregistrerPriseDistante(prise) }
        }
        watchSync.onAnnulation = { [store] annulation in
            Task { @MainActor in await store.annulerPriseDistante(annulation) }
        }
        watchSync.onActivation = { [store] in
            Task { @MainActor in store.pousserSnapshotWatch() }
        }
        watchSync.activer()
        // Widget, Siri et Centre de contrôle : leurs intents s'exécutent dans ce process, réveillé
        // sans interface, et passent par le store.
        // Pas si l'app tourne sur la base de repli en mémoire : la prise serait annoncée, puis perdue
        // avec le process. `PriseExterne` écrit alors lui-même dans la vraie base, dès qu'elle s'ouvre.
        if container === WelloShared.partagé {
            PriseExterne.relais = { [store] ml in try await store.enregistrerPriseExterne(ml: ml) }
        }
        // Observation Santé branchée dès l'init : réveillée en arrière-plan, l'app n'affiche aucune
        // scène, et un `.task` de vue ne s'exécuterait jamais. Au tout premier lancement, c'est
        // `refreshToday` qui la démarre, une fois l'autorisation demandée.
        if UserDefaults.standard.bool(forKey: HydrationStore.cléOnboardingFait) {
            store.démarrerObservationSanté()
        }
        _store = State(initialValue: store)
        _entitlements = State(initialValue: entitlements)
        _drinks = State(initialValue: DrinkCatalog())
        _theme = State(initialValue: ThemeStore())

        // Délégué des notifications branché sur le même store (actions directes).
        let delegate = NotificationCoordinator(store: store)
        self.notifDelegate = delegate
        UNUserNotificationCenter.current().delegate = delegate
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(entitlements)
                .environment(drinks)
                .environment(theme)
                .environment(diagnostics)
                .environment(avis)
                .task {
                    diagnostics.démarrer()
                    WelloLog.app.notice("lancement — Wello \(DiagnosticService.version, privacy: .public)")
                    await entitlements.démarrer()
                    theme.enforceEntitlement(unlocked: entitlements.isUnlocked(.themes))
                }
        }
        .modelContainer(container)
    }
}
