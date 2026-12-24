import Foundation

/// Une prise d'eau saisie au poignet, en attente de synchronisation vers l'iPhone.
/// Transportée par `WCSession.transferUserInfo` (file à livraison garantie) via son codec
/// dictionnaire plist-safe. Pure et testable en CLI.
public struct PriseWatch: Sendable, Equatable, Codable, Identifiable {
    public let id: UUID
    public let amountML: Int
    public let loggedAt: Date

    public init(id: UUID = UUID(), amountML: Int, loggedAt: Date = .init()) {
        self.id = id
        self.amountML = amountML
        self.loggedAt = loggedAt
    }

    /// Dictionnaire plist-safe pour `WCSession` (UUID→String, Date→Double).
    public func dictionnaire() -> [String: Any] {
        ["id": id.uuidString, "amountML": amountML, "loggedAt": loggedAt.timeIntervalSince1970]
    }

    /// Bornes d'une prise plausible : mêmes limites que la saisie manuelle de l'app (10–3000
    /// via Stepper ; on tolère 1 ml plancher), et une date ni future (> 1 h de dérive d'horloge)
    /// ni antérieure à 30 j (la file `transferUserInfo` peut livrer tard, jamais si tard).
    public static let volumePlausibleML = 1...3000
    public static let dériveFutureMax: TimeInterval = 3600
    public static let retardLivraisonMax: TimeInterval = 30 * 86_400

    /// Décodage **validant** : garde-fou du canal Watch→iPhone. Le transport WCSession est
    /// chiffré et jumelé (pas un vecteur d'attaque), mais un bug côté Watch ne doit pas pouvoir
    /// corrompre SwiftData ni Santé avec un volume négatif/énorme ou une date absurde.
    public init?(dictionnaire dict: [String: Any], maintenant: Date = .now) {
        guard let ids = dict["id"] as? String, let id = UUID(uuidString: ids),
              let ml = dict["amountML"] as? Int,
              let ts = dict["loggedAt"] as? Double else { return nil }
        let date = Date(timeIntervalSince1970: ts)
        guard Self.volumePlausibleML.contains(ml),
              date <= maintenant.addingTimeInterval(Self.dériveFutureMax),
              date >= maintenant.addingTimeInterval(-Self.retardLivraisonMax) else { return nil }
        self.init(id: id, amountML: ml, loggedAt: date)
    }
}

/// Annulation au poignet d'une prise déjà envoyée. Même transport que `PriseWatch`.
public struct AnnulationWatch: Sendable, Equatable {
    public let id: UUID
    public init(id: UUID) { self.id = id }

    public func dictionnaire() -> [String: Any] { ["annule": id.uuidString] }

    public init?(dictionnaire dict: [String: Any]) {
        guard let brut = dict["annule"] as? String, let id = UUID(uuidString: brut) else { return nil }
        self.init(id: id)
    }
}

/// Mirroir d'état poussé par l'iPhone vers la Watch (`updateApplicationContext`, coalescé,
/// dernier-état-gagne). Porte l'objectif/consommé autoritaires, les montants rapides, un profil
/// minimal (pour le recalcul autonome) et l'ensemble des `id` de prises Watch déjà acquittées
/// par l'iPhone (pour purger l'affichage optimiste). Pur et testable en CLI.
public struct WatchSyncSnapshot: Sendable, Equatable, Codable {
    public let objectifML: Int
    public let consomméML: Int
    public let quickAdds: [Int]
    public let configuré: Bool
    public let sexeRaw: String?
    public let etatPhysioRaw: String?
    public let renalBonusML: Int
    public let activitySensitivity: Double
    public let weatherSensitivity: Double
    public let manualAdjustmentML: Int
    public let acquittés: [UUID]
    public let générémLe: Date
    /// Poids pris en compte dans l'objectif (corpulence Wello+) ; `nil` si non personnalisé.
    public let bodyWeightKg: Double?
    /// Thème de couleur de l'app (`AppTheme`) ; `nil` venant d'une version antérieure.
    public let themeRaw: String?
    /// Prises du poignet supprimées, que l'iPhone ne compte pas : la montre doit les oublier. Séparées
    /// des `acquittés`, qu'elle suppose incluses dans `consomméML`. Vide venant d'une version antérieure.
    public let supprimées: [UUID]

    public init(objectifML: Int, consomméML: Int, quickAdds: [Int], configuré: Bool,
                sexeRaw: String?, etatPhysioRaw: String?, renalBonusML: Int,
                activitySensitivity: Double, weatherSensitivity: Double, manualAdjustmentML: Int,
                acquittés: [UUID], générémLe: Date,
                bodyWeightKg: Double? = nil, themeRaw: String? = nil, supprimées: [UUID] = []) {
        self.objectifML = objectifML
        self.consomméML = consomméML
        self.quickAdds = quickAdds
        self.configuré = configuré
        self.sexeRaw = sexeRaw
        self.etatPhysioRaw = etatPhysioRaw
        self.renalBonusML = renalBonusML
        self.activitySensitivity = activitySensitivity
        self.weatherSensitivity = weatherSensitivity
        self.manualAdjustmentML = manualAdjustmentML
        self.acquittés = acquittés
        self.générémLe = générémLe
        self.bodyWeightKg = bodyWeightKg
        self.themeRaw = themeRaw
        self.supprimées = supprimées
    }

    /// Vrai si ce mirroir change quelque chose pour une montre qui a déjà reçu `précédent`. L'heure de
    /// génération n'y suffit pas, mais le jour si : la montre ignore un mirroir de la veille.
    public func apporteDuNouveau(depuis précédent: WatchSyncSnapshot, calendar: Calendar = .current) -> Bool {
        func contenu(_ s: WatchSyncSnapshot) -> WatchSyncSnapshot {
            WatchSyncSnapshot(objectifML: s.objectifML, consomméML: s.consomméML, quickAdds: s.quickAdds,
                              configuré: s.configuré, sexeRaw: s.sexeRaw, etatPhysioRaw: s.etatPhysioRaw,
                              renalBonusML: s.renalBonusML, activitySensitivity: s.activitySensitivity,
                              weatherSensitivity: s.weatherSensitivity, manualAdjustmentML: s.manualAdjustmentML,
                              acquittés: s.acquittés.sorted { $0.uuidString < $1.uuidString },
                              générémLe: calendar.startOfDay(for: s.générémLe),
                              bodyWeightKg: s.bodyWeightKg, themeRaw: s.themeRaw,
                              supprimées: s.supprimées.sorted { $0.uuidString < $1.uuidString })
        }
        return contenu(self) != contenu(précédent)
    }

    /// Dictionnaire plist-safe pour `WCSession`. Les optionnels absents sont simplement omis.
    public func dictionnaire() -> [String: Any] {
        var d: [String: Any] = [
            "objectifML": objectifML,
            "consomméML": consomméML,
            "quickAdds": quickAdds,
            "configuré": configuré,
            "renalBonusML": renalBonusML,
            "activitySensitivity": activitySensitivity,
            "weatherSensitivity": weatherSensitivity,
            "manualAdjustmentML": manualAdjustmentML,
            "acquittés": acquittés.map(\.uuidString),
            "générémLe": générémLe.timeIntervalSince1970
        ]
        if let sexeRaw { d["sexeRaw"] = sexeRaw }
        if let etatPhysioRaw { d["etatPhysioRaw"] = etatPhysioRaw }
        if let bodyWeightKg { d["bodyWeightKg"] = bodyWeightKg }
        if let themeRaw { d["themeRaw"] = themeRaw }
        if !supprimées.isEmpty { d["supprimées"] = supprimées.map(\.uuidString) }
        return d
    }

    public init?(dictionnaire d: [String: Any]) {
        guard let objectifML = d["objectifML"] as? Int,
              let consomméML = d["consomméML"] as? Int,
              let quickAdds = d["quickAdds"] as? [Int],
              let configuré = d["configuré"] as? Bool,
              let renalBonusML = d["renalBonusML"] as? Int,
              let activitySensitivity = d["activitySensitivity"] as? Double,
              let weatherSensitivity = d["weatherSensitivity"] as? Double,
              let manualAdjustmentML = d["manualAdjustmentML"] as? Int,
              let acquittésRaw = d["acquittés"] as? [String],
              let ts = d["générémLe"] as? Double else { return nil }
        self.init(
            objectifML: objectifML, consomméML: consomméML, quickAdds: quickAdds, configuré: configuré,
            sexeRaw: d["sexeRaw"] as? String, etatPhysioRaw: d["etatPhysioRaw"] as? String,
            renalBonusML: renalBonusML, activitySensitivity: activitySensitivity,
            weatherSensitivity: weatherSensitivity, manualAdjustmentML: manualAdjustmentML,
            acquittés: acquittésRaw.compactMap(UUID.init(uuidString:)),
            générémLe: Date(timeIntervalSince1970: ts),
            bodyWeightKg: d["bodyWeightKg"] as? Double, themeRaw: d["themeRaw"] as? String,
            supprimées: (d["supprimées"] as? [String] ?? []).compactMap(UUID.init(uuidString:)))
    }
}
