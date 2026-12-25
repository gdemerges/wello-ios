import Foundation

/// Contenu d'un fichier de sauvegarde : tout ce qui permet de retrouver Wello sur un autre iPhone.
/// Format JSON versionné. Les caches et les achats n'en font pas partie.
public struct Sauvegarde: Codable, Sendable, Equatable {
    public static let versionCourante = 1
    /// Au-delà, ce n'est pas une sauvegarde de Wello (dix ans de prises tiennent dans ~10 Mo).
    public static let tailleMax = 50_000_000

    public struct Prise: Codable, Sendable, Equatable {
        public var ml: Int
        public var date: Date
        public var source: String
        public var boisson: String
        public var coefficient: Double
        public var santéImportée: UUID?
        public var santéÉcrite: UUID?
        public var montre: UUID?

        public init(ml: Int, date: Date, source: String, boisson: String, coefficient: Double,
                    santéImportée: UUID? = nil, santéÉcrite: UUID? = nil, montre: UUID? = nil) {
            self.ml = ml
            self.date = date
            self.source = source
            self.boisson = boisson
            self.coefficient = coefficient
            self.santéImportée = santéImportée
            self.santéÉcrite = santéÉcrite
            self.montre = montre
        }

        /// Identité d'une prise : restaurer deux fois le même fichier ne doit rien doubler.
        /// À la milliseconde, car une date perd quelques décimales en passant par le JSON.
        public var clé: String {
            if let santéImportée { return "s:\(santéImportée.uuidString)" }
            if let montre { return "m:\(montre.uuidString)" }
            return "p:\(Int64((date.timeIntervalSince1970 * 1000).rounded())):\(ml):\(boisson)"
        }

        /// Texte libre dans le fichier, recopié tel quel dans la base. Même limite sur Android.
        static let longueurBoissonMax = 64

        static let sources: Set<String> = ["app", "watch", "healthkit", "widget"]

        /// Provenance ramenée à celles que Wello connaît : du texte libre se retrouverait dans l'export
        /// CSV, où un tableur exécute ce qui commence par « = ».
        var normalisée: Prise {
            var p = self
            if !Self.sources.contains(source) { p.source = "app" }
            return p
        }

        func estValide(maintenant: Date) -> Bool {
            volumePlausibleML.contains(ml) && coefficientRange.contains(coefficient)
                && boisson.utf16.count <= Self.longueurBoissonMax
                && date.timeIntervalSince1970 > 0 && date <= maintenant.addingTimeInterval(86_400)
        }
    }

    public struct Jour: Codable, Sendable, Equatable {
        public var date: Date
        public var base, activité, météo, altitude, physiologie, rénal, corpulence, ajustement, total: Int

        public init(date: Date, base: Int, activité: Int, météo: Int, altitude: Int, physiologie: Int,
                    rénal: Int, corpulence: Int, ajustement: Int, total: Int) {
            self.date = date
            self.base = base
            self.activité = activité
            self.météo = météo
            self.altitude = altitude
            self.physiologie = physiologie
            self.rénal = rénal
            self.corpulence = corpulence
            self.ajustement = ajustement
            self.total = total
        }

        func estValide(maintenant: Date) -> Bool {
            (0...HydrationCalculator.Constantes.plafondGlobal).contains(total)
                && [base, activité, météo, altitude, physiologie, rénal, corpulence, ajustement]
                    .allSatisfy { (-10_000...10_000).contains($0) }
                && date.timeIntervalSince1970 > 0 && date <= maintenant.addingTimeInterval(86_400)
        }
    }

    public struct Profil: Codable, Sendable, Equatable {
        public var rappels: Bool
        public var sexe: String?
        public var étatPhysio: String?
        public var lithiase: Bool
        public var bonusRénal: Int
        public var montantsRapides: [Int]
        public var sensibilitéEffort: Double
        public var sensibilitéChaleur: Double
        public var ajustement: Int
        public var utilisePoids: Bool
        public var poidsKg: Double
        /// Réveil et coucher réglés à la main, en minutes depuis minuit. Absent sans réglage, et des
        /// fichiers antérieurs ; les versions qui l'ignorent lisent le reste.
        public var journée: [Int]?
        /// Cible d'urine par 24 h (ml). Absente des fichiers antérieurs.
        public var cibleUrine: Int?

        public init(rappels: Bool, sexe: String?, étatPhysio: String?, lithiase: Bool, bonusRénal: Int,
                    montantsRapides: [Int], sensibilitéEffort: Double, sensibilitéChaleur: Double,
                    ajustement: Int, utilisePoids: Bool, poidsKg: Double, journée: [Int]? = nil,
                    cibleUrine: Int? = nil) {
            self.rappels = rappels
            self.sexe = sexe
            self.étatPhysio = étatPhysio
            self.lithiase = lithiase
            self.bonusRénal = bonusRénal
            self.montantsRapides = montantsRapides
            self.sensibilitéEffort = sensibilitéEffort
            self.sensibilitéChaleur = sensibilitéChaleur
            self.ajustement = ajustement
            self.utilisePoids = utilisePoids
            self.poidsKg = poidsKg
            self.journée = journée
            self.cibleUrine = cibleUrine
        }

        /// Ramène chaque réglage dans les bornes de l'écran Profil : un fichier modifié à la main ne
        /// doit pas produire un objectif que l'app n'aurait jamais permis.
        func borné() -> Profil {
            func borne<T: Comparable>(_ v: T, _ r: ClosedRange<T>) -> T { min(max(v, r.lowerBound), r.upperBound) }
            var p = self
            p.sexe = sexe.flatMap(BiologicalSex.init(rawValue:))?.rawValue
            p.étatPhysio = étatPhysio.flatMap(PhysiologicalState.init(rawValue:))?.rawValue
            p.bonusRénal = borne(bonusRénal, RecueilUrine.apportsRéglables)
            p.montantsRapides = montantsRapides.count == 3 ? montantsRapides.map { borne($0, 50...2000) } : [150, 250, 500]
            p.sensibilitéEffort = borne(sensibilitéEffort, CalculatorTuning.multiplierRange)
            p.sensibilitéChaleur = borne(sensibilitéChaleur, CalculatorTuning.multiplierRange)
            p.ajustement = borne(ajustement, -CalculatorTuning.adjustmentLimit...CalculatorTuning.adjustmentLimit)
            p.poidsKg = borne(poidsKg, 40...150)
            p.journée = FenêtreÉveil.réglée(journée)?.minutes
            p.cibleUrine = cibleUrine.map { borne($0, RecueilUrine.ciblesRéglables) }
            return p
        }
    }

    public var version: Int
    public var crééeLe: Date
    public var profil: Profil?
    public var prises: [Prise]
    public var jours: [Jour]
    /// Coefficients de boisson personnalisés (Wello+).
    public var coefficients: [String: Double]
    /// Tests de transpiration. Absent des fichiers antérieurs à la v1.1 ; la v1.0 l'ignore.
    public var transpiration: [MesureTranspiration]?
    /// Recueils d'urine de 24 h. Absents des fichiers antérieurs, ignorés par les apps plus anciennes.
    public var urine: [RecueilUrine]?

    public init(crééeLe: Date, profil: Profil?, prises: [Prise], jours: [Jour], coefficients: [String: Double],
                transpiration: [MesureTranspiration]? = nil, urine: [RecueilUrine]? = nil) {
        self.version = Self.versionCourante
        self.crééeLe = crééeLe
        self.profil = profil
        self.prises = prises
        self.jours = jours
        self.coefficients = coefficients
        self.transpiration = transpiration
        self.urine = urine
    }

    public enum Erreur: Error, Equatable {
        /// Pas un fichier de sauvegarde Wello, ou fichier abîmé.
        case illisible
        /// Écrit par une version plus récente de l'app.
        case tropRécente
    }

    public func encoder() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return try e.encode(self)
    }

    /// Lit et assainit un fichier : entrées aberrantes écartées, réglages ramenés dans leurs bornes.
    public static func décoder(_ data: Data, maintenant: Date = .now) throws -> Sauvegarde {
        struct Entête: Decodable { let version: Int }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        guard data.count <= tailleMax, let entête = try? d.decode(Entête.self, from: data), entête.version >= 1
        else { throw Erreur.illisible }
        guard entête.version <= versionCourante else { throw Erreur.tropRécente }
        guard var s = try? d.decode(Sauvegarde.self, from: data) else { throw Erreur.illisible }
        s.prises = s.prises.filter { $0.estValide(maintenant: maintenant) }.map(\.normalisée)
        s.jours = s.jours.filter { $0.estValide(maintenant: maintenant) }
        s.coefficients = s.coefficients.filter { DrinkType(rawValue: $0.key) != nil && coefficientRange.contains($0.value) }
        s.profil = s.profil?.borné()
        s.transpiration = s.transpiration?.filter { $0.problème == nil && $0.date <= maintenant.addingTimeInterval(86_400) }
        s.urine = s.urine?.filter { $0.problème == nil && $0.fin <= maintenant.addingTimeInterval(86_400) }
        return s
    }

    /// Prises du fichier absentes de l'appareil.
    public func prisesManquantes(clésPrésentes: Set<String>) -> [Prise] {
        var vues = clésPrésentes
        return prises.filter { vues.insert($0.clé).inserted }
    }
}
