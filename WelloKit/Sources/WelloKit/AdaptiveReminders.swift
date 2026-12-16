import Foundation

/// Fenêtre d'éveil quotidienne, en minutes depuis minuit.
public struct FenêtreÉveil: Sendable, Equatable {
    public let réveilMin: Int
    public let coucherMin: Int
    public init(réveilMin: Int, coucherMin: Int) {
        self.réveilMin = réveilMin
        self.coucherMin = coucherMin
    }
    /// Repli ultime quand ni le sommeil ni l'historique ne renseignent la fenêtre.
    public static let défaut = FenêtreÉveil(réveilMin: 7 * 60, coucherMin: 21 * 60)
}

/// Un intervalle de sommeil (source HealthKit, mappé en type pur pour la dérivation testable).
public struct PériodeSommeil: Sendable {
    public let début: Date
    public let fin: Date
    public init(début: Date, fin: Date) {
        self.début = début
        self.fin = fin
    }
}

/// Les prises d'un jour, en minutes depuis minuit (ordre indifférent ; trié à l'usage).
public struct JourDePrises: Sendable {
    public let minutesDePrise: [Int]
    public init(minutesDePrise: [Int]) {
        self.minutesDePrise = minutesDePrise
    }
}

/// Planificateur pur des rappels adaptatifs : apprend les trous d'hydratation récurrents
/// et en déduit des heures de rappel préventives. Aucune dépendance UIKit/HealthKit →
/// entièrement testable via `swift test`.
public struct AdaptiveReminderPlanner: Sendable {
    // Constantes de réglage (documentées, ajustables sans toucher la logique).
    /// Fenêtre d'apprentissage glissante.
    public static let joursHistoire = 14
    /// Données minimales avant d'activer l'adaptatif (sinon rappels fixes).
    public static let minJoursPourAdaptatif = 7
    /// Durée minimale d'un « trou » d'hydratation (minutes).
    static let minGapMin = 120
    /// Fraction des jours où un créneau doit apparaître pour être « habituel ».
    static let seuilRécurrence = 0.40
    /// Anticipation : on rappelle ce nombre de minutes avant d'atteindre le seuil de trou.
    static let leadTimeMin = 15
    /// Espacement minimal entre deux rappels d'une même journée (minutes).
    static let espacementMin = 90
    /// Nombre maximal de rappels adaptatifs par jour.
    public static let plafondParJour = 6

    /// Éveil nocturne au-delà duquel deux phases de sommeil ne forment plus la même nuit.
    static let éveilNocturneMax: TimeInterval = 2 * 3600
    /// Durée sous laquelle un bloc de sommeil est une sieste, pas une nuit.
    static let duréeNuitMin: TimeInterval = 3 * 3600

    public init() {}

    /// Vrai si l'historique contient assez de jours non vides pour apprendre.
    public func aAssezDeDonnées(_ historique: [JourDePrises]) -> Bool {
        historique.filter { !$0.minutesDePrise.isEmpty }.count >= Self.minJoursPourAdaptatif
    }

    /// Fenêtre d'éveil déduite des habitudes de prises : réveil ≈ 15ᵉ percentile des 1ʳᵉˢ
    /// prises, coucher ≈ 85ᵉ percentile des dernières. `nil` si aucune donnée exploitable.
    public func fenêtreDepuisHistorique(_ historique: [JourDePrises]) -> FenêtreÉveil? {
        var premières: [Int] = []
        var dernières: [Int] = []
        for jour in historique {
            let triées = jour.minutesDePrise.sorted()
            guard let p = triées.first, let d = triées.last else { continue }
            premières.append(p)
            dernières.append(d)
        }
        guard !premières.isEmpty else { return nil }
        let réveil = Self.clampRéveil(percentile(premières, 15))
        let coucher = Self.clampCoucher(percentile(dernières, 85))
        return FenêtreÉveil(réveilMin: réveil, coucherMin: coucher)
    }

    /// Fenêtre d'éveil déduite du sommeil : réveil = médiane des fins de **nuit**, coucher = médiane
    /// des débuts de nuit. L'Apple Watch découpe une nuit en dizaines de phases (léger, profond,
    /// paradoxal) : elles sont d'abord réunies, sinon la médiane tomberait au milieu de la nuit.
    /// `nil` si aucune nuit exploitable.
    public func fenêtreDepuisSommeil(_ périodes: [PériodeSommeil],
                                     calendar: Calendar = .current) -> FenêtreÉveil? {
        let nuits = Self.nuits(périodes)
        guard !nuits.isEmpty else { return nil }
        let fins = nuits.map { Self.minuteDuJour($0.fin, calendar) }
        // Un coucher après minuit (0 h 30) prolonge la veille : 24 h 30, pas 0 h 30.
        let débuts = nuits.map { n -> Int in
            let m = Self.minuteDuJour(n.début, calendar)
            return m < 12 * 60 ? m + 24 * 60 : m
        }
        return FenêtreÉveil(réveilMin: Self.clampRéveil(médiane(fins)),
                            coucherMin: Self.clampCoucher(médiane(débuts)))
    }

    /// Réunit les phases de sommeil séparées de moins de `éveilNocturneMax`, puis écarte les siestes.
    static func nuits(_ périodes: [PériodeSommeil]) -> [PériodeSommeil] {
        var blocs: [PériodeSommeil] = []
        for p in périodes.sorted(by: { $0.début < $1.début }) {
            if let dernier = blocs.last, p.début.timeIntervalSince(dernier.fin) <= éveilNocturneMax {
                blocs[blocs.count - 1] = PériodeSommeil(début: dernier.début, fin: max(dernier.fin, p.fin))
            } else {
                blocs.append(p)
            }
        }
        return blocs.filter { $0.fin.timeIntervalSince($0.début) >= duréeNuitMin }
    }

    /// Heures de rappel pour aujourd'hui, déduites des trous d'hydratation récurrents.
    /// Préventif : chaque rappel vise `leadTime` avant que l'utilisateur n'atteigne sa durée
    /// de trou habituelle. Vide si l'objectif du jour est déjà atteint.
    public func planRappels(historique: [JourDePrises], fenêtre: FenêtreÉveil,
                            now: Date, objectifAtteint: Bool,
                            calendar: Calendar = .current) -> [Date] {
        guard !objectifAtteint else { return [] }
        // Conversion en Date d'aujourd'hui, filtrée aux heures strictement futures.
        let débutJour = calendar.startOfDay(for: now)
        return minutesHabituelles(historique: historique, fenêtre: fenêtre).compactMap { m in
            guard let d = calendar.date(byAdding: .minute, value: m, to: débutJour), d > now else { return nil }
            return d
        }
    }

    /// Minutes de rappel d'une journée type (triées, espacées, plafonnées), indépendantes du jour
    /// courant : elles servent aussi à programmer les jours suivants.
    public func minutesHabituelles(historique: [JourDePrises], fenêtre: FenêtreÉveil) -> [Int] {
        let nbJours = historique.count
        guard nbJours > 0 else { return [] }

        // 1. Minutes de rappel candidates par jour (à partir des trous > minGap).
        var minutesParHeure: [Int: [Int]] = [:]
        var joursParHeure: [Int: Int] = [:]
        for jour in historique {
            let prises = jour.minutesDePrise
                .filter { $0 >= fenêtre.réveilMin && $0 <= fenêtre.coucherMin }
                .sorted()
            let bornes = [fenêtre.réveilMin] + prises + [fenêtre.coucherMin]
            var candidats: [Int] = []
            for i in 0..<(bornes.count - 1) where bornes[i + 1] - bornes[i] > Self.minGapMin {
                let rappel = bornes[i] + Self.minGapMin - Self.leadTimeMin
                if rappel > fenêtre.réveilMin && rappel < fenêtre.coucherMin {
                    candidats.append(rappel)
                }
            }
            for h in Set(candidats.map { $0 / 60 }) { joursParHeure[h, default: 0] += 1 }
            for m in candidats { minutesParHeure[m / 60, default: []].append(m) }
        }

        // 2. Créneaux horaires « habituels » (présents sur ≥ seuilRécurrence des jours).
        let seuilJours = max(1, Int((Double(nbJours) * Self.seuilRécurrence).rounded(.up)))
        var minutesRetenues: [Int] = []
        for (h, jours) in joursParHeure where jours >= seuilJours {
            if let mins = minutesParHeure[h], !mins.isEmpty {
                minutesRetenues.append(médiane(mins))
            }
        }
        minutesRetenues.sort()

        // 3. Espacement ≥ espacementMin sur la journée entière, puis plafond.
        var planJournée: [Int] = []
        for m in minutesRetenues {
            if let dernier = planJournée.last, m - dernier < Self.espacementMin { continue }
            planJournée.append(m)
            if planJournée.count >= Self.plafondParJour { break }
        }
        return planJournée
    }

    /// Minutes depuis minuit d'une date dans le calendrier donné.
    static func minuteDuJour(_ date: Date, _ calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    // Bornes de sécurité pour ne jamais rappeler en pleine nuit.
    static func clampRéveil(_ m: Int) -> Int { min(max(m, 240), 660) }    // 4:00–11:00
    static func clampCoucher(_ m: Int) -> Int { min(max(m, 1080), 1410) } // 18:00–23:30
}

/// Rappels des jours **suivants**. Programmés d'avance, ils survivent à une journée où l'app n'est
/// pas ouverte : sans eux, un objectif atteint (ou une coupure « pour aujourd'hui ») éteignait tous
/// les rappels jusqu'à la prochaine ouverture.
public enum RappelsÀVenir {
    /// Jours programmés d'avance. Borné : iOS ne garde que 64 notifications en attente par app, et
    /// une app délaissée une semaine n'a plus à insister.
    public static let horizonJours = 7

    /// Dates aux `minutes` données pour J+1…J+`jours`, groupées par jour dans l'ordre.
    public static func dates(minutes: [Int], après now: Date, jours: Int = horizonJours,
                             calendar: Calendar = .current) -> [[Date]] {
        let débutJour = calendar.startOfDay(for: now)
        return (1...max(1, jours)).compactMap { j in
            guard let jour = calendar.date(byAdding: .day, value: j, to: débutJour) else { return nil }
            return minutes.compactMap { calendar.date(bySettingHour: $0 / 60, minute: $0 % 60, second: 0, of: jour) }
        }
    }
}

/// Percentile par rang le plus proche (p ∈ 0...100), sur une liste non vide.
func percentile(_ valeurs: [Int], _ p: Int) -> Int {
    let triées = valeurs.sorted()
    guard triées.count > 1 else { return triées.first ?? 0 }
    let rang = Int((Double(p) / 100.0 * Double(triées.count - 1)).rounded())
    return triées[min(max(rang, 0), triées.count - 1)]
}

/// Médiane entière d'une liste non vide (moyenne basse des deux centraux si pair).
func médiane(_ valeurs: [Int]) -> Int {
    let triées = valeurs.sorted()
    let n = triées.count
    guard n > 0 else { return 0 }
    if n % 2 == 1 { return triées[n / 2] }
    return (triées[n / 2 - 1] + triées[n / 2]) / 2
}
