import Foundation
import Testing
@testable import WelloKit

@Suite("PlanDuJour")
struct PlanDuJourTests {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        return c
    }()

    private func à(_ h: Int, _ m: Int = 0, mois: Int = 7, jour: Int = 9) -> Date {
        cal.date(from: DateComponents(year: 2026, month: mois, day: jour, hour: h, minute: m))!
    }

    private func plan(_ objectif: Int, _ bu: Int, _ quand: Date, verre: Int = 250,
                      dernière: Date? = nil) -> PlanDuJour {
        PlanDuJour(objectifML: objectif, consomméML: bu, maintenant: quand, verreML: verre,
                   dernièrePrise: dernière, calendar: cal)
    }

    @Test func leMatinToutLObjectifEstRéparti() {
        let p = plan(2000, 0, à(7))
        #expect(p.prises.count == 8)
        #expect(p.prévuML == 2000)
        #expect(p.suffisant)
        #expect(p.prises.last?.date == à(20))   // une heure avant le coucher (21 h)
    }

    @Test func enRetardLaProchainePriseEstMaintenant() {
        let p = plan(2000, 250, à(14))
        #expect(p.estPourMaintenant(à(14)))
        #expect(p.prévuML == 1750)
    }

    @Test func enAvanceLaProchainePriseAttend() {
        let p = plan(2000, 1500, à(12))
        #expect(!p.estPourMaintenant(à(12)))
        #expect(p.prochaine!.date > à(16))
        #expect(p.prévuML == 500)
    }

    @Test func volumesQuOnSaitServir() {
        #expect(plan(2000, 1060, à(15, 17)).prises.map(\.ml) == [250, 250, 250, 190])
        // 1010 ml : pas de cinquième prise de 10 ml.
        #expect(plan(2000, 990, à(12)).prises.map(\.ml) == [250, 250, 250, 260])
    }

    @Test func heuresRondes() {
        let p = plan(2000, 700, à(13, 2))
        #expect(p.estPourMaintenant(à(13, 2)))
        #expect(p.prises.allSatisfy { cal.component(.minute, from: $0.date) % 5 == 0 })
    }

    @Test func pasDeuxPrisesDeSuite() {
        let p = plan(2000, 250, à(14), dernière: à(13, 50))
        #expect(p.prochaine?.date == à(14, 35))
    }

    @Test func leSoirOnNeRattrapePasTout() {
        let p = plan(2000, 500, à(19, 30))
        #expect(p.prises.count == 1)
        #expect(p.prévuML == 500)
        #expect(!p.suffisant)
    }

    @Test func passéLaDernièrePriseLaJournéeEstFinie() {
        let p = plan(2000, 1060, à(21, 12))
        #expect(p.prises.isEmpty)
        #expect(p.restantML == 940)
        #expect(!p.suffisant)
    }

    @Test func objectifAtteintOuAbsent() {
        #expect(plan(2000, 2100, à(15)).prises.isEmpty)
        #expect(plan(2000, 2100, à(15)).suffisant)
        #expect(plan(0, 0, à(15)).prises.isEmpty)
    }

    @Test func avantLeRéveilLePlanCommenceAuRéveil() {
        #expect(plan(2000, 0, à(5)).prochaine!.date >= à(7))
    }

    /// Quels que soient l'heure et le retard : volumes et écarts supportables, jamais plus que le besoin.
    @Test func garanties() {
        for objectif in [1200, 2000, 4000] {
            for bu in stride(from: -200, through: objectif, by: 170) {
                for heure in 0..<24 {
                    for verre in [50, 150, 250, 750] {
                        let maintenant = à(heure, 20)
                        let p = plan(objectif, bu, maintenant, verre: verre)
                        #expect(p.prévuML <= p.restantML)
                        #expect(p.prises.allSatisfy { $0.ml > 0 && $0.ml <= 500 && $0.date >= maintenant })
                        for (a, b) in zip(p.prises, p.prises.dropFirst()) {
                            #expect(b.date.timeIntervalSince(a.date) >= 45 * 60)
                        }
                    }
                }
            }
        }
    }

    /// Passage à l'heure d'été : la dernière prise reste à 20 h à l'horloge.
    @Test func changementDHeure() {
        #expect(plan(2000, 0, à(8, mois: 3, jour: 29)).prises.last?.date == à(20, mois: 3, jour: 29))
    }
}
