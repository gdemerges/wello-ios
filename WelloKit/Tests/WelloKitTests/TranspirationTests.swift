import Foundation
import Testing
@testable import WelloKit

private func mesure(_ taux: Double, _ ressenti: Double? = 20, minutes: Int = 60, jour: Int = 1) -> MesureTranspiration {
    MesureTranspiration(date: Date(timeIntervalSince1970: Double(jour) * 86_400), minutes: minutes, avantKg: 70,
                        aprèsKg: 70 - taux * Double(minutes) / 60 / 1000, buML: 0, urineML: 0, ressentiC: ressenti)
}

@Suite struct MesureTranspirationTests {
    private func test(_ avant: Double, _ après: Double, bu: Int = 0, urine: Int = 0, minutes: Int = 60) -> MesureTranspiration {
        MesureTranspiration(date: .now, minutes: minutes, avantKg: avant, aprèsKg: après, buML: bu, urineML: urine, ressentiC: 20)
    }
    @Test func perteTientCompteDeLaBoissonEtDeLUrine() {
        let m = test(70, 69.2, bu: 500, urine: 100, minutes: 90)
        #expect(m.perteML == 1200)
        #expect(m.tauxMLh == 800)
        #expect(m.problème == nil)
    }
    @Test func mesuresInexploitables() {
        #expect(test(70, 69.5, minutes: 20).problème == .tropCourte)
        #expect(test(70, 70).problème == .incohérente)                 // aucune perte
        #expect(test(70, 60).problème == .incohérente)
        #expect(test(70, 7).problème == .incohérente)
        #expect(test(0, 0, bu: 800).problème == .incohérente)
        #expect(test(70, 69, bu: -5).problème == .incohérente)
        #expect(test(.nan, 69).problème == .incohérente)
        #expect(test(69, 69.8, bu: 1500).problème == nil)               // poids en hausse, mais sueur réelle
    }
    @Test func constats() {
        #expect(test(70, 69.2).constat == .équilibre)
        #expect(test(70, 68.2).constat == .déficit)
        #expect(test(70, 70.6, bu: 1500).constat == .excès)
    }
}

@Suite struct ProfilTranspirationTests {
    @Test func sansMesureExploitable() {
        #expect(ProfilTranspiration([]) == nil)
        #expect(ProfilTranspiration([mesure(800, minutes: 10)]) == nil)
    }
    @Test func moyenneTantQueLaChaleurNEstPasMesurée() throws {
        let deux = try #require(ProfilTranspiration([mesure(600, 10), mesure(1000, 30)]))
        #expect(!deux.estFiable)
        #expect(abs(deux.taux(ressentiC: 30) - 800) < 1)
        let mêmeTempérature = try #require(ProfilTranspiration([mesure(600, 20), mesure(800, 21), mesure(1000, 22)]))
        #expect(abs(mêmeTempérature.taux(ressentiC: 30) - 800) < 1)
    }
    @Test func tendanceAvecLaChaleur() throws {
        let p = try #require(ProfilTranspiration([mesure(600, 10), mesure(800, 20), mesure(1000, 30)]))
        #expect(p.estFiable)
        #expect(abs(p.taux(ressentiC: 25) - 900) < 1)
        #expect(abs(p.taux(ressentiC: 45) - 1060) < 1)      // pas d'extrapolation au-delà de 33 °C
        #expect(abs(p.taux(ressentiC: nil) - 800) < 1)
        #expect(p.couvre(32) && !p.couvre(38) && !p.couvre(nil))
    }
    @Test func tendanceAberranteBornée() throws {
        let inverse = try #require(ProfilTranspiration([mesure(1000, 10), mesure(800, 20), mesure(600, 30)]))
        #expect(abs(inverse.taux(ressentiC: 30) - 800) < 1)
        let raide = try #require(ProfilTranspiration([mesure(200, 10), mesure(1200, 15), mesure(3000, 20)]))
        #expect(raide.taux(ressentiC: 20) <= raide.tauxMoyenMLh + 60 * 5 + 1)
    }
    @Test func gardeLesPlusRécentes() throws {
        let p = try #require(ProfilTranspiration((1...20).map { mesure($0 <= 8 ? 2000 : 800, jour: $0) }))
        #expect(p.mesures.count == 12)
        #expect(abs(p.tauxMoyenMLh - 800) < 1)
    }
}

@Suite struct PlanSéanceTests {
    @Test func séanceTypique() {
        let p = PlanSéance(tauxMLh: 1000, minutes: 60, poidsKg: 70)
        #expect(p.perteML == 1000)
        #expect(p.gorgées == 3 && p.parQuartHeureML == 200)
        #expect(p.avantML == 200 && p.aprèsML == 200)
    }
    @Test func courteSansPrises() {
        let p = PlanSéance(tauxMLh: 900, minutes: 30, poidsKg: 70)
        #expect(p.pendantML == 0)
        #expect(p.avantML == 200 && p.aprèsML == 250)
    }
    /// La garantie de sécurité : jamais plus que la perte, quelles que soient les conditions.
    @Test func jamaisPlusQueLaPerte() {
        for taux in stride(from: 0.0, through: 3500, by: 130) {
            for minutes in stride(from: 0, through: 700, by: 7) {
                for poids in [30.0, 70, 150] {
                    let p = PlanSéance(tauxMLh: taux, minutes: minutes, poidsKg: poids)
                    #expect(p.totalML <= p.perteML)
                    #expect(p.parQuartHeureML <= 200 && p.avantML <= 500 && p.aprèsML >= 0)
                }
            }
        }
    }
}

@Suite struct SauvegardeTranspirationTests {
    @Test func allerRetourEtAncienFichier() throws {
        let m = mesure(800), fausse = mesure(800, minutes: 5)
        let s = Sauvegarde(crééeLe: .now, profil: nil, prises: [], jours: [], coefficients: [:], transpiration: [m, fausse])
        #expect(try Sauvegarde.décoder(s.encoder()).transpiration == [m])
        let ancien = Data(#"{"version":1,"crééeLe":1,"prises":[],"jours":[],"coefficients":{}}"#.utf8)
        #expect(try Sauvegarde.décoder(ancien).transpiration == nil)
    }
}

@Suite struct DuréeHabituelleTests {
    @Test func médianeDesSéances() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .gmt
        let jour = Date(timeIntervalSince1970: 1_750_000_000)
        let h = [50, 60, 90].enumerated().map { i, m in
            SéancePassée(début: jour.addingTimeInterval(Double(-7 * (i + 1)) * 86_400), kcal: 400, minutes: m)
        }
        #expect(try #require(BriefingMatin.séanceProbable(le: jour, historique: h, calendar: cal)).durée == 60)
    }
}
