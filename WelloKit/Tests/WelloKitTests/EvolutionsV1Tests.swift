import Testing
import Foundation
@testable import WelloKit

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Paris")!
    return c
}()
private func date(_ jour: Int, _ h: Int, _ m: Int = 0) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 12, day: jour, hour: h, minute: m))!
}

@Suite struct RelanceActivitéTests {
    private func décision(_ enCours: Bool, _ début: Date?, _ now: Date) -> RelanceActivité {
        RelanceActivité.décider(enCours: enCours, débutéeÀ: début, maintenant: now, calendar: cal)
    }
    @Test func enCoursSeMetÀJour() { #expect(décision(true, date(10, 8), date(10, 9)) == .mettreÀJour) }
    @Test func premièreFoisDémarre() { #expect(décision(false, nil, date(10, 9)) == .démarrer) }
    @Test func balayéeResteFerméeCeJourLà() { #expect(décision(false, date(10, 8), date(10, 9)) == .laisserFermée) }
    @Test func expiréeAprèsHuitHeuresSeRelance() { #expect(décision(false, date(10, 8), date(10, 16)) == .démarrer) }
    @Test func lendemainSeRelance() { #expect(décision(false, date(10, 23), date(11, 6)) == .démarrer) }
}

@Suite struct RappelPostSéanceTests {
    private func opportun(_ now: Date, coupé: Bool = false, atteint: Bool = false) -> Bool {
        RappelPostSéance.estOpportun(maintenant: now, coupéAujourdhui: coupé, objectifAtteint: atteint, calendar: cal)
    }
    @Test func enJournée() { #expect(opportun(date(10, 18))) }
    @Test func jamaisLaNuit() {
        #expect(!opportun(date(10, 23)))
        #expect(!opportun(date(10, 20, 56)))      // partirait à 21 h 01
        #expect(!opportun(date(10, 6)))
    }
    @Test func respecteCoupureEtObjectif() {
        #expect(!opportun(date(10, 18), coupé: true))
        #expect(!opportun(date(10, 18), atteint: true))
    }
}

@Suite struct BriefingMatinTests {
    private let homme = CalculatorInputs(sex: .homme, activeEnergyKcal: 0, weather: nil)

    @Test func séanceRécurrenteReconnue() {
        // Jeudis 3, 10 et 17 décembre ; cible : jeudi 24.
        let h = [SéancePassée(début: date(3, 18), kcal: 400), SéancePassée(début: date(10, 18, 30), kcal: 500),
                 SéancePassée(début: date(17, 19), kcal: 600)]
        #expect(BriefingMatin.séanceProbable(le: date(24, 0), historique: h, calendar: cal)
                == SéanceProbable(minute: 18 * 60 + 30, kcal: 500))
        #expect(BriefingMatin.séanceProbable(le: date(23, 0), historique: h, calendar: cal) == nil)
        #expect(BriefingMatin.séanceProbable(le: date(24, 0), historique: Array(h.dropLast()), calendar: cal) == nil)
    }

    @Test func plusieursSéancesUnMêmeJourComptentPourUneSemaine() {
        let h = [SéancePassée(début: date(17, 8), kcal: 100), SéancePassée(début: date(17, 12), kcal: 200),
                 SéancePassée(début: date(17, 18), kcal: 300)]
        #expect(BriefingMatin.séanceProbable(le: date(24, 0), historique: h, calendar: cal) == nil)
    }

    @Test func chaleurEtSéanceSAdditionnent() {
        let b = BriefingMatin.préparer(entrées: homme, météo: WeatherSnapshot(apparentTemperatureC: 33),
                                       séance: SéanceProbable(minute: 1080, kcal: 400))
        #expect(b == Briefing(chaleurC: 33, séanceMinute: 1080, supplémentML: 700))
    }

    @Test func jourCalmeNeDitRien() {
        #expect(BriefingMatin.préparer(entrées: homme, météo: WeatherSnapshot(apparentTemperatureC: 20), séance: nil) == nil)
        #expect(BriefingMatin.préparer(entrées: homme, météo: WeatherSnapshot(apparentTemperatureC: 28), séance: nil) == nil)
        // L'altitude seule n'est pas une nouvelle du jour.
        #expect(BriefingMatin.préparer(entrées: homme, météo: WeatherSnapshot(apparentTemperatureC: 10, altitudeM: 4000),
                                       séance: nil) == nil)
    }

    @Test func utileJusquÀLaSéance() {
        let séance = Briefing(chaleurC: 33, séanceMinute: 1080, supplémentML: 700)
        #expect(séance.estUtile(à: 1079) && !séance.estUtile(à: 1080))
        let chaleur = Briefing(chaleurC: 33, séanceMinute: nil, supplémentML: 300)
        #expect(chaleur.estUtile(à: 600) && !chaleur.estUtile(à: 900))
    }
}

/// Santé et la météo peuvent renvoyer n'importe quel nombre : aucun ne doit faire planter l'app.
@Suite struct ValeursExternesTests {
    @Test(arguments: [1e300, .infinity, .nan, -1e300])
    func objectifToujoursCalculable(_ v: Double) {
        let b = HydrationCalculator().calculate(CalculatorInputs(
            sex: .homme, activeEnergyKcal: v, weather: WeatherSnapshot(apparentTemperatureC: v, altitudeM: v)))
        #expect((2000...4000).contains(b.totalML))
        #expect((0...SéancePassée.kcalMax).contains(SéancePassée(début: .now, kcal: v).kcal))
    }

    @Test func volumesImportés() {
        #expect(volumeImporté(249.6) == 250)
        for v in [0, -250, 0.2, 10_001, 1e300, .infinity, .nan] { #expect(volumeImporté(v) == nil) }
    }
}

@Suite struct SauvegardeTests {
    private let now = date(20, 12)
    private func profil() -> Sauvegarde.Profil {
        .init(rappels: true, sexe: "homme", étatPhysio: nil, lithiase: false, bonusRénal: 1000,
              montantsRapides: [150, 250, 500], sensibilitéEffort: 1, sensibilitéChaleur: 1, ajustement: 0,
              utilisePoids: false, poidsKg: 70)
    }
    private func sauvegarde(_ prises: [Sauvegarde.Prise], profil: Sauvegarde.Profil? = nil) -> Sauvegarde {
        Sauvegarde(crééeLe: now, profil: profil, prises: prises, jours: [], coefficients: ["coffee": 0.9, "lave": 1])
    }

    @Test func allerRetourSansDoublon() throws {
        let prise = Sauvegarde.Prise(ml: 250, date: Date(timeIntervalSince1970: 1_797_000_000.123456), source: "app",
                                     boisson: "water", coefficient: 1)
        let relue = try Sauvegarde.décoder(try sauvegarde([prise, prise], profil: profil()).encoder(), maintenant: now)
        #expect(relue.profil == profil())
        #expect(relue.coefficients == ["coffee": 0.9])
        #expect(relue.prisesManquantes(clésPrésentes: []).count == 1)
        #expect(relue.prisesManquantes(clésPrésentes: [prise.clé]).isEmpty)
    }

    @Test func écarteLesValeursAberrantes() throws {
        var p = profil()
        p.sexe = "martien"; p.ajustement = 99_999; p.montantsRapides = [1]; p.poidsKg = 900
        let mauvaises = [Sauvegarde.Prise(ml: -5, date: now, source: "app", boisson: "water", coefficient: 1),
                         Sauvegarde.Prise(ml: 250, date: now, source: "app", boisson: "water", coefficient: 40),
                         Sauvegarde.Prise(ml: 250, date: .distantFuture, source: "app", boisson: "water", coefficient: 1)]
        let relue = try Sauvegarde.décoder(try sauvegarde(mauvaises, profil: p).encoder(), maintenant: now)
        #expect(relue.prises.isEmpty)
        #expect(relue.profil?.sexe == nil)
        #expect(relue.profil?.ajustement == CalculatorTuning.adjustmentLimit)
        #expect(relue.profil?.montantsRapides == [150, 250, 500])
        #expect(relue.profil?.poidsKg == 150)
    }

    @Test func provenanceInconnueRamenéeÀLApp() throws {
        let prises = ["=1+1", "watch"].map {
            Sauvegarde.Prise(ml: 250, date: now, source: $0, boisson: "water", coefficient: 1)
        }
        let relue = try Sauvegarde.décoder(try sauvegarde(prises).encoder(), maintenant: now)
        #expect(relue.prises.map(\.source) == ["app", "watch"])
    }

    @Test func refuseUnFichierÉtrangerOuPlusRécent() {
        #expect(throws: Sauvegarde.Erreur.illisible) { try Sauvegarde.décoder(Data("bonjour".utf8)) }
        #expect(throws: Sauvegarde.Erreur.illisible) { try Sauvegarde.décoder(Data(#"{"version":1}"#.utf8)) }
        #expect(throws: Sauvegarde.Erreur.tropRécente) { try Sauvegarde.décoder(Data(#"{"version":9}"#.utf8)) }
    }
}

@Suite struct BoissonDécriteTests {
    private func ml(_ b: String, _ c: String? = nil, cité: Int? = nil, _ n: Int = 1) -> Int? {
        BoissonDécrite.depuis(boisson: b, contenant: c, volumeCité: cité, nombre: n)?.ml
    }
    @Test func volumesUsuels() {
        #expect(ml("coffee") == 150)
        #expect(ml("coffee", "espresso", 2) == 80)
        #expect(ml("soda", "can") == 330)
        #expect(ml("wine", "glass") == 125)
        #expect(ml("water", "flask") == 750)
    }
    @Test func volumeCitéLEmporte() { #expect(ml("water", "bottle", cité: 1000) == 1000) }
    @Test func volumeInventéÉcarté() {
        func retenu(_ annoncé: Int, _ phrase: String, seule: Bool = false) -> Int? {
            BoissonDécrite.volumeRetenu(annoncé: annoncé, dans: phrase, seuleBoisson: seule)
        }
        #expect(retenu(1000, "un grand café et deux canettes de coca") == nil)
        #expect(retenu(1000, "1 latte et 2 cafés") == nil)
        #expect(retenu(0, "33 cl de bière", seule: true) == 330)          // oublié par le modèle
        #expect(retenu(1000, "33cl de bière et un thé") == nil)
        #expect(retenu(330, "33cl de bière et un thé") == 330)
        #expect(retenu(0, "1,5 L d'eau", seule: true) == 1500)
        #expect(retenu(0, "1.5 litres of water", seule: true) == 1500)
        #expect(retenu(237, "8 oz of coffee and a tea") == 237)
        #expect(retenu(500, "コーヒーを一杯と水を500ml飲んだ") == 500)
        #expect(retenu(0, "喝了500毫升水", seule: true) == 500)
        #expect(retenu(500, "un demi-litre d'eau") == 500)
        #expect(retenu(0, "99999999999999999999 l d'eau", seule: true) == nil)
    }
    @Test func incohérencesRefusées() {
        #expect(ml("pétrole") == nil)
        #expect(ml("water", "bottle", 20) == nil)
        #expect(ml("water", nil, cité: Int.max, 3) == nil)
        #expect(ml("water", "glass", 0) == nil)
    }
}

@Suite struct SauvegardeTexteLibreTests {
    /// Le nom de boisson est du texte libre recopié dans la base : démesuré, la prise est écartée.
    @Test func boissonDémesuréeÉcartée() throws {
        func prise(_ boisson: String) -> Sauvegarde.Prise {
            .init(ml: 250, date: Date(timeIntervalSince1970: 1_700_000_000), source: "app", boisson: boisson, coefficient: 1)
        }
        let s = Sauvegarde(crééeLe: .now, profil: nil,
                           prises: [prise("water"), prise(String(repeating: "a", count: 64)),
                                    prise(String(repeating: "a", count: 65))],
                           jours: [], coefficients: [:])
        #expect(try Sauvegarde.décoder(s.encoder()).prises.map(\.boisson.count) == [5, 64])
    }
}
