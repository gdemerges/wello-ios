import Foundation

/// Que faire de la Live Activity du jour quand l'état change ?
///
/// iOS termine lui-même une activité au bout de 8 h : il faut alors en relancer une. Mais si elle a
/// disparu plus tôt, c'est que l'utilisateur l'a balayée, et la rouvrir à chaque verre serait pénible.
/// Le système ne dit pas laquelle des deux causes a joué ; l'âge de l'activité, si.
public enum RelanceActivité: Sendable, Equatable {
    case mettreÀJour, démarrer, laisserFermée

    /// Durée de vie maximale qu'iOS accorde à une activité en cours.
    public static let duréeMax: TimeInterval = 8 * 3600

    public static func décider(enCours: Bool, débutéeÀ: Date?, maintenant: Date,
                               calendar: Calendar = .current) -> RelanceActivité {
        if enCours { return .mettreÀJour }
        guard let débutéeÀ, calendar.isDate(débutéeÀ, inSameDayAs: maintenant) else { return .démarrer }
        let âge = maintenant.timeIntervalSince(débutéeÀ)
        return (0..<duréeMax).contains(âge) ? .laisserFermée : .démarrer
    }
}

/// Le rappel « bois après ta séance » respecte les mêmes limites que les autres.
public enum RappelPostSéance {
    /// Délai entre la détection de la séance et la notification.
    public static let délai: TimeInterval = 5 * 60

    /// `fenêtre` : journée réglée par l'utilisateur, 7 h – 21 h sinon.
    public static func estOpportun(maintenant: Date, coupéAujourdhui: Bool, objectifAtteint: Bool,
                                   fenêtre: FenêtreÉveil = .défaut, calendar: Calendar = .current) -> Bool {
        guard !coupéAujourdhui, !objectifAtteint else { return false }
        let envoi = maintenant.addingTimeInterval(délai)
        return (fenêtre.réveilMin..<fenêtre.coucherMin).contains(AdaptiveReminderPlanner.minuteDuJour(envoi, calendar))
    }
}
