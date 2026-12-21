import Foundation

/// Une prise conseillée pour le reste de la journée.
public struct PriseConseillée: Sendable, Equatable, Identifiable {
    public let date: Date
    public let ml: Int
    public var id: Date { date }

    public init(date: Date, ml: Int) {
        self.date = date
        self.ml = ml
    }
}

/// Quand et combien boire d'ici le coucher. Répartit ce qui reste en prises supportables, sans
/// jamais demander de tout rattraper d'un coup : le soir, une partie du retard est abandonnée.
public struct PlanDuJour: Sendable, Equatable {
    /// Prises à venir, dans l'ordre. Vide si l'objectif est atteint ou la journée finie.
    public let prises: [PriseConseillée]
    /// Ce qui reste pour atteindre l'objectif.
    public let restantML: Int

    public var prochaine: PriseConseillée? { prises.first }
    public var prévuML: Int { prises.reduce(0) { $0 + $1.ml } }
    /// Faux si le retard ne se rattrape plus raisonnablement avant le coucher.
    public var suffisant: Bool { prévuML >= restantML }

    /// Dernière prise une heure avant le coucher : au-delà, elle se paie en réveils nocturnes.
    static let margeCoucher = 60
    /// Écart minimal entre deux prises (minutes).
    static let écartMin = 45
    /// Volume maximal d'une prise. Avec `écartMin`, le plan reste sous 670 ml/h, en deçà de ce que
    /// les reins éliminent (800 à 1000 ml/h).
    static let maxParPrise = 500
    private static let pas = 50
    /// Heures arrondies à 5 minutes : « 16 h 37 » afficherait une précision que le calcul n'a pas.
    private static let grain = 5

    /// - Parameters:
    ///   - verreML: contenance habituelle, qui fixe le nombre de prises.
    ///   - dernièrePrise: retarde la suivante, pour ne pas en conseiller deux de suite.
    public init(objectifML: Int, consomméML: Int, maintenant: Date, fenêtre: FenêtreÉveil = .défaut,
                verreML: Int = 250, dernièrePrise: Date? = nil, calendar: Calendar = .current) {
        let restant = objectifML > 0 ? max(0, objectifML - max(0, consomméML)) : 0
        restantML = restant
        let minuteActuelle = AdaptiveReminderPlanner.minuteDuJour(maintenant, calendar)
        let fin = (fenêtre.coucherMin - Self.margeCoucher) / Self.grain * Self.grain
        guard restant > 0, fin > fenêtre.réveilMin else { prises = []; return }

        var début = max(minuteActuelle, fenêtre.réveilMin)
        if let dernièrePrise, dernièrePrise <= maintenant, calendar.isDate(dernièrePrise, inSameDayAs: maintenant) {
            début = max(début, AdaptiveReminderPlanner.minuteDuJour(dernièrePrise, calendar) + Self.écartMin)
        }
        func arrondiHaut(_ minute: Int) -> Int { (minute + Self.grain - 1) / Self.grain * Self.grain }
        début = arrondiHaut(début)
        guard début <= fin else { prises = []; return }

        let verre = min(max(verreML, 100), Self.maxParPrise)
        // Dans les temps, la prochaine prise attend que le rythme régulier la réclame ; en retard,
        // c'est maintenant.
        let rythme = Double(fin - fenêtre.réveilMin) / Double(objectifML)
        let voulue = fenêtre.réveilMin + Int(Double(max(0, consomméML) + verre / 2) * rythme)
        début = min(max(début, arrondiHaut(voulue)), fin)

        let places = (fin - début) / Self.écartMin + 1
        let volumes = Self.volumes(restant: restant, verre: verre, places: places)
        let écart = volumes.count > 1 ? Double(fin - début) / Double(volumes.count - 1) : 0

        let jour = calendar.startOfDay(for: maintenant)
        prises = volumes.enumerated().compactMap { i, ml in
            let minute = (début + Int(Double(i) * écart)) / Self.grain * Self.grain
            // Heure murale : « minuit + n minutes » décalerait le plan les jours de changement d'heure.
            guard let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: jour)
            else { return nil }
            return PriseConseillée(date: max(date, maintenant), ml: ml)
        }
    }

    /// Découpe `restant` en au plus `places` volumes qu'on sait servir (multiples de 50 ml), le
    /// reliquat à la fin, sans finir sur une gorgée isolée.
    private static func volumes(restant: Int, verre: Int, places: Int) -> [Int] {
        let nombre = min(places, Int((Double(restant) / Double(verre)).rounded(.up)))
        let part = (restant + nombre - 1) / nombre
        let parPrise = min(maxParPrise, (part + pas - 1) / pas * pas)
        var volumes: [Int] = []
        var reste = restant
        while reste > 0, volumes.count < nombre {
            volumes.append(min(parPrise, reste))
            reste -= parPrise
        }
        if let dernier = volumes.last, dernier < 100, volumes.count > 1,
           volumes[volumes.count - 2] + dernier <= maxParPrise {
            volumes.removeLast()
            volumes[volumes.count - 1] += dernier
        }
        return volumes
    }

    /// La prochaine prise est-elle à prendre tout de suite ?
    public func estPourMaintenant(_ maintenant: Date) -> Bool {
        prochaine.map { $0.date.timeIntervalSince(maintenant) < 5 * 60 } ?? false
    }
}
