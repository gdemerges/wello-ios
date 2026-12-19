import Foundation

/// Une séance de sport passée, pour repérer les habitudes.
public struct SéancePassée: Sendable, Equatable {
    public let début: Date
    public let kcal: Double
    public init(début: Date, kcal: Double) {
        self.début = début
        self.kcal = kcal
    }
}

/// Séance attendue un jour donné, déduite des semaines précédentes.
public struct SéanceProbable: Sendable, Equatable {
    /// Heure habituelle, en minutes depuis minuit.
    public let minute: Int
    public let kcal: Double
    public init(minute: Int, kcal: Double) {
        self.minute = minute
        self.kcal = kcal
    }
}

/// Ce que la journée demandera de plus qu'un jour calme (ni chaleur, ni séance).
public struct Briefing: Sendable, Equatable {
    /// Ressenti maximal (°C), renseigné seulement s'il relève l'objectif.
    public let chaleurC: Int?
    /// Heure de la séance attendue (minutes depuis minuit), seulement si elle relève l'objectif.
    public let séanceMinute: Int?
    /// Supplément total (ml), plafond de sécurité compris.
    public let supplémentML: Int

    public init(chaleurC: Int?, séanceMinute: Int?, supplémentML: Int) {
        self.chaleurC = chaleurC
        self.séanceMinute = séanceMinute
        self.supplémentML = supplémentML
    }

    /// La séance est encore à venir, ou la matinée laisse le temps de s'organiser pour la chaleur.
    public func estUtile(à minute: Int) -> Bool {
        if let séanceMinute { return minute < séanceMinute }
        return minute < BriefingMatin.finDeMatinée
    }
}

public enum BriefingMatin {
    /// Semaines observées, et nombre de semaines où la séance doit avoir eu lieu pour être attendue.
    public static let semaines = 4
    static let récurrenceMin = 3
    /// Au-delà, « pars avec ta gourde » n'a plus d'intérêt.
    static let finDeMatinée = 14 * 60
    /// En dessous, l'annonce n'apprend rien.
    static let supplémentMin = 100

    /// Séance habituelle de ce jour de la semaine : présente au moins 3 des 4 dernières semaines.
    public static func séanceProbable(le jour: Date, historique: [SéancePassée],
                                      calendar: Calendar = .current) -> SéanceProbable? {
        let cible = calendar.startOfDay(for: jour)
        var minutes: [Int] = []
        var énergies: [Int] = []
        for semaine in 1...semaines {
            guard let passé = calendar.date(byAdding: .day, value: -7 * semaine, to: cible) else { continue }
            let duJour = historique.filter { calendar.isDate($0.début, inSameDayAs: passé) }
            // La plus longue de la journée donne l'heure ; leur somme donne l'effort.
            guard let principale = duJour.max(by: { $0.kcal < $1.kcal }), principale.kcal > 0 else { continue }
            minutes.append(AdaptiveReminderPlanner.minuteDuJour(principale.début, calendar))
            énergies.append(Int(duJour.reduce(0) { $0 + $1.kcal }.rounded()))
        }
        guard minutes.count >= récurrenceMin else { return nil }
        return SéanceProbable(minute: médiane(minutes), kcal: Double(médiane(énergies)))
    }

    /// Compare la journée attendue à un jour calme, avec le même calcul que l'objectif.
    /// - Parameter entrées: profil de l'utilisateur ; énergie et météo y sont ignorées.
    /// - Returns: `nil` s'il n'y a rien d'utile à annoncer.
    public static func préparer(entrées: CalculatorInputs, météo: WeatherSnapshot?,
                                séance: SéanceProbable?) -> Briefing? {
        let calcul = HydrationCalculator()
        func objectif(_ kcal: Double, _ météo: WeatherSnapshot?) -> GoalBreakdown {
            calcul.calculate(CalculatorInputs(sex: entrées.sex, activeEnergyKcal: kcal, weather: météo,
                                              physiologicalState: entrées.physiologicalState,
                                              renalBonusML: entrées.renalBonusML,
                                              bodyWeightKg: entrées.bodyWeightKg, tuning: entrées.tuning))
        }
        let attendu = objectif(séance?.kcal ?? 0, météo)
        // L'altitude n'est pas une nouvelle du jour : elle reste dans le jour calme.
        let calme = objectif(0, météo.map { WeatherSnapshot(apparentTemperatureC: 0, altitudeM: $0.altitudeM) })
        let supplément = attendu.totalML - calme.totalML
        guard supplément >= supplémentMin else { return nil }
        return Briefing(chaleurC: attendu.weatherBonusML > 0 ? météo.map { Int($0.apparentTemperatureC.rounded()) } : nil,
                        séanceMinute: attendu.activityBonusML > 0 ? séance?.minute : nil,
                        supplémentML: supplément)
    }
}
