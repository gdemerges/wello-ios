import Foundation
import Testing
@testable import WelloKit

private let début = Date(timeIntervalSince1970: 1_798_000_000)
private func passage(_ heures: Double, _ ml: Int) -> RecueilUrine.Passage {
    .init(date: début.addingTimeInterval(heures * 3600), ml: ml)
}
private func recueil(_ ml: Int, heures: Double = 24, bu: Int = 3000, objectif: Int = 3000,
                     apport: Int = 1000) -> RecueilUrine {
    RecueilUrine(début: début, fin: début.addingTimeInterval(heures * 3600),
                 passages: [passage(heures / 2, ml / 2), passage(heures, ml - ml / 2)], bu: bu, objectif: objectif, apport: apport)
}

/// Mêmes cas que `RecueilUrineTest.kt` : les deux apps doivent répondre pareil.
@Suite struct RecueilUrineTests {
    @Test func ramenéÀ24Heures() {
        #expect(recueil(1800).volume24hML == 1800)
        #expect(recueil(1800, heures: 20).volume24hML == 2160)
        #expect(recueil(1800, heures: 27).volume24hML == 1600)
    }

    @Test func recueilsInexploitables() {
        #expect(recueil(1800).problème == nil)
        #expect(recueil(1800, heures: 19).problème == .tropCourt)
        #expect(recueil(1800, heures: 29).problème == .trou)
        #expect(recueil(100).problème == .incohérent)
        #expect(recueil(5000).problème == .incohérent)                  // 2 500 ml en un passage
        #expect(recueil(1800, bu: -1).problème == .incohérent)
        #expect(RecueilUrine(début: début, fin: début, passages: [], bu: 0, objectif: 0, apport: 0).problème == .tropCourt)
        var horsBornes = recueil(1800)
        horsBornes.passages[0].date = début.addingTimeInterval(-60)
        #expect(horsBornes.problème == .incohérent)
    }

    @Test func sArrêteAuPassageLePlusProcheDe24Heures() {
        let tous = [passage(27, 300), passage(3, 200), passage(23.5, 400), passage(12, 250)]
        #expect(RecueilUrine.retenus(tous, début: début).map(\.ml) == [200, 250, 400])
        #expect(RecueilUrine.retenus([], début: début).isEmpty)
    }

    @Test func conseils() {
        func conseil(_ r: RecueilUrine) -> ConseilUrine { ConseilUrine(r, cibleML: 2500) }
        #expect(conseil(recueil(2600)) == .atteint)
        #expect(conseil(recueil(2460)) == .atteint)                       // à la précision de la mesure près
        #expect(conseil(recueil(1800, bu: 2000)) == .tenirObjectif)
        #expect(conseil(recueil(2250)) == .augmenter(apportML: 1300))
        #expect(conseil(recueil(1000)) == .augmenter(apportML: 1500))     // borné
        #expect(conseil(recueil(1800, apport: 1500)) == .avisMédical)
        #expect(conseil(recueil(3800, apport: 1500)) == .réduire(apportML: 500))
        #expect(conseil(recueil(3800, apport: 500)) == .boireMoins)
        #expect(conseil(recueil(3800, bu: 4500, apport: 1500)) == .boireMoins)
        #expect(conseil(recueil(2400, apport: 0)) == .augmenter(apportML: 500))
        #expect(conseil(recueil(1800, bu: 0, objectif: 0)) == .augmenter(apportML: 1500))
    }
}

@Suite struct RapportRénalTests {
    @Test func joursRévolusSeulement() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        let maintenant = Date(timeIntervalSince1970: 1_798_200_000)
        let minuit = cal.startOfDay(for: maintenant)
        func jour(_ n: Int) -> Date { cal.date(byAdding: .day, value: -n, to: minuit)! }
        func total(_ n: Int, _ bu: Int) -> DatedTotal { DatedTotal(date: jour(n), total: DailyTotal(consumedML: bu, goalML: 2500)) }
        let fini = RecueilUrine(début: maintenant.addingTimeInterval(-90_000), fin: maintenant.addingTimeInterval(-3600),
                                passages: [.init(date: maintenant.addingTimeInterval(-3600), ml: 1500)], bu: 2000, objectif: 2500, apport: 1000)
        var ancien = fini
        ancien.début = jour(60)
        ancien.fin = jour(59)
        ancien.passages[0].date = jour(59)
        let r = RapportRénal(nombreJours: 30, totaux: [total(0, 9000), total(1, 2600), total(2, 2000), total(3, 0), total(31, 9000)],
                             prises: [(jour(1), .water, 1500), (jour(1), .coffee, 500), (jour(0), .soda, 5000), (jour(40), .soda, 5000)],
                             recueils: [ancien, fini], maintenant: maintenant, calendar: cal)
        #expect(r.jours.count == 30 && r.jours.last?.date == jour(1))
        #expect(r.joursNotés == 2 && r.joursAtteints == 1 && r.moyenneML == 2300)
        #expect(r.parts == [.init(famille: .water, pourcent: 75), .init(famille: .caffeine, pourcent: 25)])
        #expect(r.recueils == [fini])
    }

    @Test func périodeVide() {
        let r = RapportRénal(nombreJours: 30, totaux: [], prises: [], recueils: [], maintenant: début)
        #expect(r.moyenneML == 0 && r.parts.isEmpty && r.jours.count == 30)
    }
}
