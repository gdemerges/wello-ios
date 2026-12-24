import Foundation

/// Une boisson dans un volume donné, telle que l'utilisateur la prend d'habitude.
public struct BoissonHabituelle: Sendable, Hashable, Identifiable {
    public let boisson: DrinkType
    public let ml: Int
    public var id: Self { self }

    public init(boisson: DrinkType, ml: Int) {
        self.boisson = boisson
        self.ml = ml
    }
}

/// Repère ce que l'utilisateur boit souvent, pour le noter d'un seul toucher.
public enum BoissonsHabituelles {
    /// Profondeur d'historique étudiée (jours).
    public static let jours = 30
    /// Jours distincts à partir desquels une prise est une habitude.
    static let joursMin = 3
    /// Une prise faite à cette heure-ci, à deux heures près, compte triple : le café du matin passe
    /// devant la tisane du soir.
    static let proximité = 120
    private static let poidsProche = 3

    /// - Parameters:
    ///   - montantsEau: volumes d'eau déjà proposés par les boutons d'ajout.
    ///   - eauSeule: vrai sans Wello+, qui réserve le choix de la boisson.
    /// - Returns: les plus probables maintenant, dans un ordre stable (boisson puis volume). L'alcool
    ///   n'est jamais proposé : l'app n'a pas à le suggérer.
    public static func repérer(_ prises: [(boisson: DrinkType, ml: Int, date: Date)], montantsEau: [Int],
                               eauSeule: Bool, maintenant: Date, max nombre: Int = 3,
                               calendar: Calendar = .current) -> [BoissonHabituelle] {
        guard let début = calendar.date(byAdding: .day, value: -jours, to: maintenant) else { return [] }
        let minute = AdaptiveReminderPlanner.minuteDuJour(maintenant, calendar)
        var datesParBoisson: [BoissonHabituelle: [Date]] = [:]
        for p in prises where p.date >= début && p.date <= maintenant && p.ml > 0 {
            guard p.boisson.family != .alcohol else { continue }
            if p.boisson == .water ? montantsEau.contains(p.ml) : eauSeule { continue }
            datesParBoisson[BoissonHabituelle(boisson: p.boisson, ml: p.ml), default: []].append(p.date)
        }
        func score(_ dates: [Date]) -> Int {
            dates.reduce(0) { total, date in
                let écart = abs(AdaptiveReminderPlanner.minuteDuJour(date, calendar) - minute)
                // De part et d'autre de minuit, 23 h 30 et 0 h 30 sont voisins.
                return total + (min(écart, 1440 - écart) <= proximité ? poidsProche : 1)
            }
        }
        func rang(_ b: BoissonHabituelle) -> (Int, Int) {
            (DrinkType.allCases.firstIndex(of: b.boisson) ?? 0, b.ml)
        }
        return datesParBoisson
            .filter { Set($0.value.map(calendar.startOfDay(for:))).count >= joursMin }
            .map { (habitude: $0.key, score: score($0.value)) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : rang($0.habitude) < rang($1.habitude) }
            .prefix(nombre)
            .map(\.habitude)
            .sorted { rang($0) < rang($1) }
    }
}
