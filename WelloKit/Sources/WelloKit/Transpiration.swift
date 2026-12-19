import Foundation

/// Un test de transpiration : pesée avant et après une séance, boisson et urine entre les deux.
public struct MesureTranspiration: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// Pesée d'après.
    public var date: Date
    public var minutes: Int
    public var avantKg: Double
    public var aprèsKg: Double
    public var buML: Int
    public var urineML: Int
    /// Température ressentie pendant la séance (°C) ; `nil` si inconnue.
    public var ressentiC: Double?

    public init(id: UUID = UUID(), date: Date, minutes: Int, avantKg: Double, aprèsKg: Double,
                buML: Int, urineML: Int, ressentiC: Double?) {
        self.id = id
        self.date = date
        self.minutes = minutes
        self.avantKg = avantKg
        self.aprèsKg = aprèsKg
        self.buML = buML
        self.urineML = urineML
        self.ressentiC = ressentiC
    }

    /// Sueur perdue : 1 kg ≈ 1 L, corrigé de ce qui est entré et sorti autrement. La part de poids
    /// perdue en respirant et en brûlant des réserves est négligée : sur 1 à 2 h, elle reste petite
    /// devant la précision d'un pèse-personne.
    public var perteML: Int { Int(((avantKg - aprèsKg) * 1000).rounded()) + buML - urineML }
    public var tauxMLh: Double { minutes > 0 ? Double(perteML) * 60 / Double(minutes) : 0 }
    /// Variation de poids (%), négative en cas de perte.
    public var variationPoids: Double { avantKg > 0 ? (aprèsKg - avantKg) / avantKg * 100 : 0 }

    public static let poids = 30.0...250.0
    /// En dessous, l'erreur d'une balance (± 100 g) pèse trop dans le résultat.
    public static let durées = 30...600
    public static let ressentis = -20.0...55.0
    static let volumes = 0...10_000
    /// Au-delà des valeurs observées chez l'humain, c'est une pesée ou une saisie fausse.
    static let taux = 100.0...3500.0

    public enum Problème: Sendable, Equatable {
        case tropCourte
        /// Poids, durée, volume ou débit hors du possible.
        case incohérente
    }

    /// `nil` si la mesure est exploitable.
    public var problème: Problème? {
        guard minutes >= Self.durées.lowerBound else { return .tropCourte }
        guard minutes <= Self.durées.upperBound, Self.poids.contains(avantKg), Self.poids.contains(aprèsKg),
              Self.volumes.contains(buML), Self.volumes.contains(urineML),
              ressentiC.map(Self.ressentis.contains) ?? true,
              abs(variationPoids) <= 10, Self.taux.contains(tauxMLh) else { return .incohérente }
        return nil
    }

    public enum Constat: Sendable, Equatable {
        case équilibre
        /// Plus de 2 % du poids perdus : seuil à partir duquel la performance baisse.
        case déficit
        /// Poids en hausse : bu plus que transpiré, la situation à risque (hyponatrémie).
        case excès
    }

    public var constat: Constat {
        // 0,3 % : marge d'erreur d'une pesée.
        if variationPoids > 0.3 { return .excès }
        return variationPoids < -2 ? .déficit : .équilibre
    }
}

/// Ce que les tests apprennent de la transpiration d'une personne.
public struct ProfilTranspiration: Sendable, Equatable {
    /// Les plus récents seulement : la transpiration change avec l'entraînement et l'acclimatation.
    static let mesuresRetenues = 12
    public static let mesuresFiables = 3
    /// Écart de ressenti (°C) nécessaire pour que les tests révèlent l'effet de la chaleur.
    static let écartMin = 5.0
    /// Effet plausible de la chaleur (ml/h par °C) : une pente hors de ces bornes traduit le bruit
    /// de quelques pesées, pas la physiologie.
    static let pentes = 0.0...60.0
    /// On ne prolonge pas la tendance au-delà de cet écart (°C) avec les tests réalisés.
    static let marge = 3.0

    public let mesures: [MesureTranspiration]

    /// `nil` sans mesure exploitable.
    public init?(_ toutes: [MesureTranspiration]) {
        let retenues = toutes.filter { $0.problème == nil }.sorted { $0.date > $1.date }.prefix(Self.mesuresRetenues)
        guard !retenues.isEmpty else { return nil }
        mesures = Array(retenues)
    }

    public var estFiable: Bool { mesures.count >= Self.mesuresFiables }
    public var tauxMoyenMLh: Double { mesures.reduce(0) { $0 + $1.tauxMLh } / Double(mesures.count) }

    private var plage: ClosedRange<Double>? {
        let t = mesures.compactMap(\.ressentiC)
        guard let min = t.min(), let max = t.max() else { return nil }
        return min...max
    }

    /// Le ressenti visé est-il proche des conditions déjà testées ?
    public func couvre(_ ressentiC: Double?) -> Bool {
        guard let ressentiC, let plage else { return false }
        return (plage.lowerBound - Self.marge...plage.upperBound + Self.marge).contains(ressentiC)
    }

    /// Transpiration attendue (ml/h). Sans assez de tests à des températures différentes, c'est la
    /// moyenne : mieux vaut un chiffre simple qu'une tendance inventée.
    public func taux(ressentiC: Double?) -> Double {
        let points = mesures.compactMap { m in m.ressentiC.map { (x: $0, y: m.tauxMLh) } }
        guard let ressentiC, let plage, points.count >= Self.mesuresFiables,
              plage.upperBound - plage.lowerBound >= Self.écartMin else { return tauxMoyenMLh }
        let n = Double(points.count)
        let mx = points.reduce(0) { $0 + $1.x } / n
        let my = points.reduce(0) { $0 + $1.y } / n
        let variance = points.reduce(0) { $0 + ($1.x - mx) * ($1.x - mx) }
        let covariance = points.reduce(0) { $0 + ($1.x - mx) * ($1.y - my) }
        let pente = min(max(covariance / variance, Self.pentes.lowerBound), Self.pentes.upperBound)
        let x = min(max(ressentiC, plage.lowerBound - Self.marge), plage.upperBound + Self.marge)
        return min(max(my + pente * (x - mx), MesureTranspiration.taux.lowerBound), MesureTranspiration.taux.upperBound)
    }
}

/// Quoi boire autour d'une séance. **Le total ne dépasse jamais la perte attendue** : boire plus
/// qu'on ne transpire expose à l'hyponatrémie, plus dangereuse qu'un léger déficit.
public struct PlanSéance: Sendable, Equatable {
    public let perteML: Int
    public let avantML: Int
    public let parQuartHeureML: Int
    public let gorgées: Int
    public let aprèsML: Int

    public var pendantML: Int { parQuartHeureML * gorgées }
    public var totalML: Int { avantML + pendantML + aprèsML }

    public static let durées = 15...360
    /// En dessous, boire pendant l'effort n'apporte rien.
    static let duréeAvecPrises = 45
    /// Au-delà, l'eau seule ne suffit plus : la sueur emporte aussi du sel.
    public static let duréeAvecSel = 90
    /// Part de la perte couverte pendant l'effort : viser 100 % ne laisserait aucune marge d'erreur.
    static let partPendant = 0.7
    /// Absorption confortable à l'effort : 800 ml/h.
    static let maxParQuartHeure = 200
    static let avantParKg = 5.0
    static let avantMax = 500

    /// - Parameter tauxMLh: transpiration attendue pour ces conditions.
    public init(tauxMLh: Double, minutes: Int, poidsKg: Double) {
        let minutes = min(max(minutes, Self.durées.lowerBound), Self.durées.upperBound)
        let perte = max(0, tauxMLh) * Double(minutes) / 60
        // Dernière prise un quart d'heure avant la fin.
        let prises = minutes >= Self.duréeAvecPrises ? (minutes - 1) / 15 : 0
        let parPrise = prises > 0 ? min(perte * Self.partPendant / Double(prises), Double(Self.maxParQuartHeure)) : 0
        func arrondi(_ v: Double, _ pas: Int) -> Int { Int(max(0, v) / Double(pas)) * pas }   // par défaut
        perteML = Int(perte)
        gorgées = prises
        parQuartHeureML = arrondi(parPrise, 10)
        let reste = perte - Double(parQuartHeureML * prises)
        avantML = arrondi(min(reste / 2, poidsKg * Self.avantParKg, Double(Self.avantMax)), 50)
        aprèsML = arrondi(reste - Double(avantML), 50)
    }
}
