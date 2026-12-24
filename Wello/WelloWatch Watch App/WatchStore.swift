import Foundation
import SwiftUI
import WidgetKit
import WelloKit

/// Orchestrateur de l'app Watch. Détient l'`ÉtatHydratationWatch` (réconciliation pure), persiste
/// la file de prises locales (survit au relaunch), pousse les prises à l'iPhone et applique les
/// snapshots reçus. Source d'affichage : `progress`/`configuré`/`quickAdds`.
@MainActor
@Observable
final class WatchStore {
    private(set) var état = ÉtatHydratationWatch()

    private let connectivity: WatchConnectivityClient
    private let healthKit: HealthKitWatchService
    private let défauts = UserDefaults.standard
    private static let cléPrises = "wello.watch.prisesLocales"

    init(connectivity: WatchConnectivityClient = .init(),
         healthKit: HealthKitWatchService = .init()) {
        self.connectivity = connectivity
        self.healthKit = healthKit
        état = ÉtatHydratationWatch(prisesLocales: chargerPrises())
        connectivity.onSnapshot = { [weak self] snap in
            Task { @MainActor in self?.appliquer(snap) }
        }
        connectivity.onActivation = { [weak self] in
            Task { @MainActor in self?.renvoyerEnAttente() }
        }
        connectivity.activer()
    }

    var configuré: Bool { état.configuré }
    var progress: WidgetProgress { état.progress }
    var quickAdds: [Int] { état.quickAdds }
    var peutAnnuler: Bool { état.peutAnnuler }
    var thème: AppTheme { état.snapshot?.themeRaw.flatMap(AppTheme.init(rawValue:)) ?? .glacier }

    /// Demande l'accès HealthKit et lit l'énergie des séances (recalcul autonome de l'objectif).
    /// Rappelé à chaque retour au premier plan : le jour a pu changer.
    /// Renvoie aussi les prises encore non acquittées (débloque celles coincées par une file
    /// `transferUserInfo` lente) ; la dédup `watchUUID` côté iPhone rend ce renvoi inoffensif.
    func démarrer() async {
        renvoyerEnAttente()
        await healthKit.requestAuthorization()
        état.mettreÀJourÉnergie(await healthKit.énergieActiveDuJour())
        publierComplication()   // l'objectif a pu monter via l'énergie active locale
    }

    private func renvoyerEnAttente() {
        for prise in état.prisesEnAttente { connectivity.envoyer(prise) }
    }

    /// Ajoute une prise : affichage optimiste + envoi à l'iPhone + persistance.
    func ajouter(ml: Int) {
        let prise = PriseWatch(amountML: ml)
        état.ajouterPrise(prise)
        connectivity.envoyer(prise)
        sauvegarderPrises()
        publierComplication()
    }

    /// Annule la dernière prise du jour saisie au poignet, y compris côté iPhone.
    func annulerDernière() {
        guard let annulée = état.annulerDernière() else { return }
        connectivity.envoyer(AnnulationWatch(id: annulée.id))
        sauvegarderPrises()
        publierComplication()
    }

    private func appliquer(_ snap: WatchSyncSnapshot) {
        état.appliquer(snap)
        sauvegarderPrises()   // purge des acquittées persistée
        publierComplication()
    }

    /// Publie l'état affichable vers la complication de cadran (process séparé) et demande son
    /// rafraîchissement. Appelé après toute mutation qui peut changer progression ou objectif ; sans
    /// effet si la complication affiche déjà ces valeurs.
    private func publierComplication() {
        guard WelloWatchShared.lire() != (état.progress, état.configuré) else { return }
        WelloWatchShared.écrire(progress: état.progress, configuré: état.configuré)
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Persistance de la file locale

    private func chargerPrises() -> [PriseWatch] {
        guard let data = défauts.data(forKey: Self.cléPrises),
              let prises = try? JSONDecoder().decode([PriseWatch].self, from: data) else { return [] }
        return prises
    }

    private func sauvegarderPrises() {
        let data = try? JSONEncoder().encode(état.prisesLocales)
        défauts.set(data, forKey: Self.cléPrises)
    }
}
