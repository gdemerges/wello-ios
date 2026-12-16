import Testing
import Foundation
@testable import WelloKit

@Suite("Premium")
struct PremiumTests {

    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    @Test("free ne déverrouille aucune feature premium")
    func freeVerrouille() {
        let e = Entitlements(status: .free)
        for f in PremiumFeature.allCases {
            #expect(e.isUnlocked(f) == false)
        }
    }

    @Test("plus déverrouille toutes les features")
    func plusDéverrouille() {
        let e = Entitlements(status: .plus)
        for f in PremiumFeature.allCases {
            #expect(e.isUnlocked(f) == true)
        }
    }

    @Test("historyVisibleSince : plus = illimité (nil)")
    func historiquePlus() {
        #expect(historyVisibleSince(status: .plus, now: .now, calendar: utc) == nil)
    }

    @Test("historyVisibleSince : free = début du jour 6 jours avant aujourd'hui (7 jours inclus)")
    func historiqueFree() {
        let now = utc.date(from: DateComponents(year: 2026, month: 6, day: 4, hour: 15, minute: 30))!
        let attendu = utc.date(from: DateComponents(year: 2026, month: 5, day: 29, hour: 0, minute: 0))!
        #expect(historyVisibleSince(status: .free, now: now, calendar: utc) == attendu)
    }

    @Test("Droit révolu : seule une expiration ou une révocation prouvée verrouille")
    func droitRévolu() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func t(_ expiration: TimeInterval?, révoqué: Bool = false) -> ValiditéDroit.Transaction {
            .init(expiration: expiration.map(now.addingTimeInterval), révocation: révoqué ? now : nil)
        }
        #expect(!ValiditéDroit.estRévolu([], maintenant: now))                      // scan vide
        #expect(!ValiditéDroit.estRévolu([t(86_400)], maintenant: now))             // en cours
        #expect(!ValiditéDroit.estRévolu([t(-86_400)], maintenant: now))            // dans la tolérance
        #expect(ValiditéDroit.estRévolu([t(-3 * 86_400)], maintenant: now))         // expiré
        #expect(ValiditéDroit.estRévolu([t(nil, révoqué: true)], maintenant: now))  // remboursé
        #expect(!ValiditéDroit.estRévolu([t(-3 * 86_400), t(nil)], maintenant: now)) // achat à vie valide
    }
}
