import SwiftUI
import SwiftData
import WelloKit
import OSLog

@main
struct WelloApp: App {
    @UIApplicationDelegateAdaptor private var délégué: DéléguéApp
    @State private var assemblage: Assemblage

    /// Monté dès l'init : réveillée en arrière-plan (Santé, montre, widget), l'app n'affiche aucune scène.
    init() {
        _assemblage = State(initialValue: Assemblage())
        // App fermée pendant un partage : l'export ou la sauvegarde, en clair, restait dans `tmp/`.
        HydrationExporter.nettoyer()
        // Les versions d'avant la session éphémère de `WeatherService` y ont laissé des adresses
        // contenant la position. Rien d'autre n'utilise ce cache.
        Task.detached(priority: .utility) { URLCache.shared.removeAllCachedResponses() }
    }

    var body: some Scene {
        WindowGroup { Racine(assemblage: assemblage) }
    }
}

/// Injecte les services courants. `.id` : remontés sur une autre base, toute l'interface repart d'eux.
private struct Racine: View {
    let assemblage: Assemblage

    var body: some View {
        let s = assemblage.services
        RootView()
            .environment(s.store)
            .environment(s.entitlements)
            .environment(s.drinks)
            .environment(s.theme)
            .environment(s.diagnostics)
            .environment(s.avis)
            .modelContainer(s.container)
            .task {
                s.diagnostics.démarrer()
                WelloLog.app.notice("lancement — Wello \(DiagnosticService.version, privacy: .public)")
                await s.entitlements.démarrer()
                s.theme.enforceEntitlement(unlocked: s.entitlements.isUnlocked(.themes))
            }
            .id(ObjectIdentifier(s.container))
    }
}
