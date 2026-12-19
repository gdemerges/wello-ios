import Foundation
import Testing
@testable import WelloKit

@Suite("HeurePrise")
struct HeurePriseTests {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        return c
    }

    private func date(_ jour: Int, _ heure: Int, _ minute: Int = 0, mois: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: mois, day: jour, hour: heure, minute: minute))!
    }

    @Test("Aujourd'hui : de minuit à maintenant, jamais au-delà")
    func aujourdhui() {
        let maintenant = date(19, 14, 30)
        let plage = HeurePrise.plage(jour: maintenant, maintenant: maintenant, calendar: cal)
        #expect(plage == date(19, 0)...maintenant)
        #expect(HeurePrise.parDéfaut(jour: maintenant, maintenant: maintenant, calendar: cal) == maintenant)
    }

    @Test("Jour passé : la journée entière, midi par défaut")
    func jourPassé() {
        let maintenant = date(19, 14, 30)
        let plage = HeurePrise.plage(jour: date(17, 9), maintenant: maintenant, calendar: cal)
        #expect(plage.lowerBound == date(17, 0))
        #expect(plage.upperBound == date(18, 0).addingTimeInterval(-1))
        #expect(HeurePrise.parDéfaut(jour: date(17, 9), maintenant: maintenant, calendar: cal) == date(17, 12))
    }

    @Test("Changement d'heure : la plage ne déborde pas sur le lendemain")
    func changementDHeure() {
        // 25 octobre 2026 : journée de 25 h à Paris.
        let plage = HeurePrise.plage(jour: date(25, 8, mois: 10), maintenant: date(27, 8, mois: 10), calendar: cal)
        #expect(plage.upperBound == date(26, 0, mois: 10).addingTimeInterval(-1))
    }

    @Test("Horloge reculée : plage réduite à un instant, jamais invalide")
    func jourFutur() {
        let plage = HeurePrise.plage(jour: date(20, 10), maintenant: date(19, 10), calendar: cal)
        #expect(plage.lowerBound == plage.upperBound)
    }
}
