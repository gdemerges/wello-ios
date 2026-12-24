import Foundation
import ActivityKit
import WelloKit

/// Gère la Live Activity d'hydratation du jour : démarrage, mises à jour à chaque changement, fin
/// quand il n'y a plus d'objectif (nouveau jour non calculé).
///
/// Entièrement inerte si l'utilisateur a désactivé les Live Activities (réglages) ou si le
/// système ne les supporte pas : aucune erreur remontée, l'app reste utilisable normalement.
@MainActor
final class LiveActivityManager {
    private typealias Activité = Activity<HydrationActivityAttributes>
    private let défauts: UserDefaults
    private static let cléDébut = "wello.liveActivity.debut"

    init(défauts: UserDefaults = .standard) {
        self.défauts = défauts
    }

    /// Activités réellement affichées, relues à chaque fois : une référence gardée en mémoire
    /// survivait à la fin de l'activité (8 h, ou balayée), et plus rien ne s'affichait ensuite.
    private var enCours: [Activité] {
        Activité.activities.filter { $0.activityState == .active || $0.activityState == .stale }
    }

    /// Démarre la Live Activity si aucune n'est en cours, sinon met à jour son contenu.
    /// Sans objectif calculé (`objectifML == 0`), termine une éventuelle activité résiduelle.
    func mettreÀJour(consomméML: Int, objectifML: Int) {
        guard objectifML > 0 else { terminer(); return }
        let maintenant = Date.now
        let état = HydrationActivityAttributes.ContentState(consomméML: consomméML, objectifML: objectifML,
                                                             themeRaw: WelloTheme.current.rawValue)
        // Périmée à minuit : personne ne réveille l'app à cette heure-là, mais le système redessine
        // alors l'activité, qui cesse d'afficher le total de la veille.
        let cal = Calendar.current
        let minuit = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: maintenant))
        let contenu = ActivityContent(state: état, staleDate: minuit)
        let activités = enCours
        switch RelanceActivité.décider(enCours: !activités.isEmpty,
                                       débutéeÀ: défauts.object(forKey: Self.cléDébut) as? Date,
                                       maintenant: maintenant) {
        case .mettreÀJour:
            // Déjà à jour : une mise à jour identique redessinerait l'écran verrouillé pour rien.
            let périmées = activités.filter { $0.content.state != état || $0.content.staleDate != minuit }
            guard !périmées.isEmpty else { return }
            Task { for a in périmées { await a.update(contenu) } }
        case .démarrer:
            guard ActivityAuthorizationInfo().areActivitiesEnabled,
                  (try? Activité.request(attributes: HydrationActivityAttributes(), content: contenu,
                                         pushType: nil)) != nil else { return }
            défauts.set(maintenant, forKey: Self.cléDébut)
        case .laisserFermée:
            break
        }
    }

    /// Termine immédiatement la Live Activity en cours (objectif indisponible).
    func terminer() {
        défauts.removeObject(forKey: Self.cléDébut)
        let activités = enCours
        Task { for a in activités { await a.end(nil, dismissalPolicy: .immediate) } }
    }
}
