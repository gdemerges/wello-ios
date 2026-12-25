import Foundation

/// Urines mesurées sur environ 24 h. En prévention des calculs rénaux, c'est ce volume qui compte :
/// la boisson n'est que le moyen de l'atteindre.
public struct RecueilUrine: Codable, Sendable, Equatable, Identifiable {
    public struct Passage: Codable, Sendable, Equatable {
        public var date: Date
        public var ml: Int

        public init(date: Date, ml: Int) {
            self.date = date
            self.ml = ml
        }
    }

    public var id: UUID
    /// Vessie vidée sans mesurer : le compte part de là.
    public var début: Date
    /// Dernier passage compté.
    public var fin: Date
    public var passages: [Passage]
    /// Hydratation notée dans Wello entre `début` et `fin`.
    public var bu: Int
    /// Objectif du jour où le recueil a commencé ; 0 si inconnu.
    public var objectif: Int
    /// Apport rénal en vigueur pendant le recueil : le conseil part de là, pas d'un réglage changé depuis.
    public var apport: Int

    public init(id: UUID = UUID(), début: Date, fin: Date, passages: [Passage], bu: Int, objectif: Int, apport: Int) {
        self.id = id
        self.début = début
        self.fin = fin
        self.passages = passages
        self.bu = bu
        self.objectif = objectif
        self.apport = apport
    }

    public var totalML: Int { passages.reduce(0) { $0 + $1.ml } }
    public var heures: Double { fin.timeIntervalSince(début) / 3600 }
    public var volume24hML: Int { surUnJour(totalML) }
    public var bu24hML: Int { surUnJour(bu) }

    /// Ramené à 24 h pile, à 10 ml près : un verre gradué ne fait pas mieux.
    private func surUnJour(_ ml: Int) -> Int {
        heures > 0 ? Int((Double(ml) * 24 / heures / 10).rounded()) * 10 : 0
    }

    /// Repère de l'Association européenne d'urologie : plus de 2,5 L d'urine par 24 h.
    public static let cibleParDéfaut = 2500
    public static let ciblesRéglables = 2000...3000
    /// Volumes admis pour un passage.
    public static let volumesPassage = 10...2000
    public static let passagesMax = 40
    /// Apports rénaux réglables dans le profil.
    public static let apportsRéglables = 500...1500
    /// En dehors, ramener à 24 h ajouterait trop d'erreur : la nuit et le jour ne se valent pas.
    static let durées = 20.0...28.0
    static let volumes = 200...10_000

    public enum Problème: Sendable, Equatable {
        case tropCourt
        /// Aucun passage noté autour de 24 h.
        case trou
        case incohérent
    }

    /// `nil` si le recueil est exploitable.
    public var problème: Problème? {
        guard !passages.isEmpty, heures >= Self.durées.lowerBound else { return .tropCourt }
        guard heures <= Self.durées.upperBound else { return .trou }
        guard passages.count <= Self.passagesMax,
              passages.allSatisfy({ Self.volumesPassage.contains($0.ml) && $0.date >= début && $0.date <= fin }),
              Self.volumes.contains(volume24hML), (0...20_000).contains(bu),
              (0...HydrationCalculator.Constantes.plafondGlobal).contains(objectif),
              (0...Self.apportsRéglables.upperBound).contains(apport) else { return .incohérent }
        return nil
    }

    /// Passages à compter : jusqu'à celui qui tombe le plus près de 24 h. Les suivants appartiennent
    /// déjà à la journée d'après.
    public static func retenus(_ passages: [Passage], début: Date) -> [Passage] {
        let triés = passages.sorted { $0.date < $1.date }
        guard let dernier = triés.min(by: { écart($0, début) < écart($1, début) }) else { return [] }
        return triés.filter { $0.date <= dernier.date }
    }

    private static func écart(_ p: Passage, _ début: Date) -> TimeInterval {
        abs(p.date.timeIntervalSince(début) - 86_400)
    }
}

/// Que faire d'un recueil. Un changement d'apport est seulement proposé : il se décide avec le médecin.
public enum ConseilUrine: Sendable, Equatable {
    case atteint
    /// Trop peu d'urine, mais trop peu bu aussi : relever un objectif non tenu ne servirait à rien.
    case tenirObjectif
    case augmenter(apportML: Int)
    /// Trop peu d'urine malgré l'apport maximal.
    case avisMédical
    case réduire(apportML: Int)
    case boireMoins

    /// Précision d'une mesure au verre gradué.
    static let tolérance = 50
    /// Au-delà de la cible, boire davantage n'apporte plus rien.
    static let excès = 1000

    public init(_ r: RecueilUrine, cibleML: Int) {
        let apports = RecueilUrine.apportsRéglables
        let volume = r.volume24hML
        if volume < cibleML - Self.tolérance {
            if Double(r.bu24hML) < Double(r.objectif) * 0.9 { self = .tenirObjectif; return }
            let proposé = min(apports.upperBound, max(apports.lowerBound, r.apport + (cibleML - volume + 99) / 100 * 100))
            self = proposé > r.apport ? .augmenter(apportML: proposé) : .avisMédical
        } else if volume >= cibleML + Self.excès {
            // Bu plus que l'objectif : c'est l'habitude qui est en cause, pas le réglage.
            let dépassé = r.objectif > 0 && Double(r.bu24hML) > Double(r.objectif) * 1.1
            let proposé = max(apports.lowerBound, r.apport - (volume - cibleML) / 100 * 100)
            self = !dépassé && proposé < r.apport ? .réduire(apportML: proposé) : .boireMoins
        } else {
            self = .atteint
        }
    }
}

/// Contenu du rapport remis au médecin : les jours révolus d'une période, sans la journée en cours.
public struct RapportRénal: Sendable, Equatable {
    public struct Jour: Sendable, Equatable {
        public let date: Date
        public let buML: Int
        public let objectifML: Int
    }
    public struct Part: Sendable, Equatable {
        public let famille: DrinkFamily
        public let pourcent: Int
    }

    public static let périodes = [30, 90]

    /// Un par date de la période, y compris sans rien de noté.
    public let jours: [Jour]
    /// Part de chaque famille dans le volume bu, la plus grande d'abord.
    public let parts: [Part]
    /// Du plus récent au plus ancien.
    public let recueils: [RecueilUrine]

    public init(nombreJours: Int, totaux: [DatedTotal], prises: [(date: Date, boisson: DrinkType, ml: Int)],
                recueils: [RecueilUrine], maintenant: Date, calendar: Calendar = .current) {
        let aujourdhui = calendar.startOfDay(for: maintenant)
        let dates = (1...max(1, nombreJours)).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: aujourdhui) }
        let parDate = Dictionary(totaux.map { (calendar.startOfDay(for: $0.date), $0.total) }, uniquingKeysWith: { a, _ in a })
        jours = dates.map { Jour(date: $0, buML: parDate[$0]?.consumedML ?? 0, objectifML: parDate[$0]?.goalML ?? 0) }

        let début = dates.first ?? aujourdhui
        var parFamille: [DrinkFamily: Int] = [:]
        for p in prises where p.date >= début && p.date < aujourdhui { parFamille[p.boisson.family, default: 0] += p.ml }
        let total = parFamille.values.reduce(0, +)
        parts = total == 0 ? [] : DrinkFamily.allCases.compactMap { f in
            let part = Int((Double(parFamille[f] ?? 0) * 100 / Double(total)).rounded())
            return part > 0 ? Part(famille: f, pourcent: part) : nil
        }.sorted { $0.pourcent > $1.pourcent }
        // Un recueil fini ce matin compte : c'est souvent celui qu'on vient montrer.
        self.recueils = recueils.filter { $0.problème == nil && $0.fin >= début && $0.fin <= maintenant }
            .sorted { $0.fin > $1.fin }
    }

    private var notés: [Jour] { jours.filter { $0.buML > 0 } }
    public var joursNotés: Int { notés.count }
    public var joursAtteints: Int { notés.filter { $0.objectifML > 0 && $0.buML >= $0.objectifML }.count }
    /// Sur les jours notés : un jour oublié n'est pas un jour sans boire.
    public var moyenneML: Int { notés.isEmpty ? 0 : notés.reduce(0) { $0 + $1.buML } / notés.count }
}
