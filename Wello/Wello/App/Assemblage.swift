import SwiftUI
import SwiftData
import UserNotifications
import WelloKit
import OSLog

/// Services de l'app, montés sur la base partagée.
///
/// iOS peut lancer l'app avant le premier déverrouillage qui suit un redémarrage : base et préférences
/// sont alors illisibles. L'app démarre sur une base vide en mémoire, puis tout est remonté sur la vraie
/// base dès qu'elle s'ouvre. Sans cela, elle restait vide jusqu'à la fin du process.
@MainActor
@Observable
final class Assemblage {
    struct Services {
        let container: ModelContainer
        let store: HydrationStore
        let entitlements: EntitlementStore
        let drinks: DrinkCatalog
        let theme: ThemeStore
        /// Crashs/blocages livrés par MetricKit au lancement suivant, conservés localement.
        let diagnostics: DiagnosticService
        /// Arbitre de la demande d'avis App Store (sollicitée sur un objectif atteint, jamais à l'ouverture).
        let avis: ReviewPrompter
    }

    private(set) var services: Services
    private(set) var persistant: Bool

    @ObservationIgnored private let watchSync: WatchConnectivityService
    /// Délégué des notifications, retenu ici (la propriété `delegate` du centre est faible).
    @ObservationIgnored private var notifDelegate: NotificationCoordinator?
    @ObservationIgnored private let ouvrirBase: @MainActor () -> ModelContainer?
    @ObservationIgnored private var observateurs: [NSObjectProtocol] = []

    init(ouvrirBase: @escaping @MainActor () -> ModelContainer? = { WelloShared.persistant }) {
        self.ouvrirBase = ouvrirBase
        let watchSync = WatchConnectivityService()
        self.watchSync = watchSync
        let base = ouvrirBase()
        persistant = base != nil
        services = Self.monter(sur: base ?? WelloShared.enMémoire(), watchSync: base == nil ? nil : watchSync)
        brancher()
        if base == nil {
            WelloLog.données.error("base inaccessible au lancement : démarrage en mémoire")
            attendreLaBase()
        }
    }

    /// `watchSync` nil : base de repli, dont la montre ne doit rien recevoir.
    private static func monter(sur container: ModelContainer, watchSync: WatchConnectivityService?) -> Services {
        let entitlements = EntitlementStore(store: StoreKitService())
        // Avant le store : le mirroir de la montre et la Live Activity portent le thème.
        let theme = ThemeStore()
        let store = HydrationStore(
            modelContext: container.mainContext,
            healthKit: HealthKitService(),
            weather: WeatherService(),
            location: LocationService(),
            notifications: NotificationService(),
            watchSync: watchSync ?? MockWatchSync(),
            rappelsAdaptatifsDébloqués: { entitlements.isUnlocked(.adaptiveReminders) }
        )
        return Services(container: container, store: store, entitlements: entitlements, drinks: DrinkCatalog(),
                        theme: theme, diagnostics: DiagnosticService(), avis: ReviewPrompter())
    }

    /// Relie le système au store courant.
    private func brancher() {
        let store = services.store
        // Actions directes des notifications.
        let delegate = NotificationCoordinator(store: store)
        notifDelegate = delegate
        UNUserNotificationCenter.current().delegate = delegate

        // Rien d'autre sur la base de repli : la montre croirait ses prises enregistrées et les
        // oublierait, et celle d'un widget serait annoncée puis perdue avec le process.
        // `PriseExterne` écrit alors lui-même dans la vraie base, dès qu'elle s'ouvre.
        guard persistant else { return }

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
        PriseExterne.relais = { [store] ml in try await store.enregistrerPriseExterne(ml: ml) }
        PointDuJourIntent.relais = { [store] in store.pointDuJour() }
        // Observation Santé branchée dès l'init : réveillée en arrière-plan, l'app n'affiche aucune
        // scène, et un `.task` de vue ne s'exécuterait jamais. Au tout premier lancement, c'est
        // `refreshToday` qui la démarre, une fois l'autorisation demandée.
        if UserDefaults.standard.bool(forKey: HydrationStore.cléOnboardingFait) {
            store.démarrerObservationSanté()
        }
    }

    /// Réessaie au déverrouillage, et à chaque retour au premier plan (autre cause : disque plein,
    /// verrou SQLite).
    private func attendreLaBase() {
        for nom in [UIApplication.protectedDataDidBecomeAvailableNotification,
                    UIApplication.willEnterForegroundNotification,
                    UIApplication.didBecomeActiveNotification] {
            observateurs.append(NotificationCenter.default.addObserver(forName: nom, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rouvrirSiNécessaire() }
            })
        }
    }

    /// Remonte tous les services sur la vraie base si elle s'ouvre enfin. Les préférences sont relues
    /// aussi (thème, boissons, droit Wello+), et ce qui a été saisi entre-temps est reporté.
    func rouvrirSiNécessaire() {
        guard !persistant, let base = ouvrirBase() else { return }
        let repli = services
        let nouveaux = Self.monter(sur: base, watchSync: watchSync)
        nouveaux.store.reprendre(depuis: repli.container.mainContext)
        repli.diagnostics.arrêter()
        persistant = true
        services = nouveaux
        brancher()
        observateurs.forEach(NotificationCenter.default.removeObserver)
        observateurs = []
        WelloLog.données.notice("base rouverte après un démarrage en mémoire")
    }
}
