import Foundation
import WelloKit

/// Implémentations factices pour les SwiftUI previews et le développement hors device.
struct MockHealthKitService: HealthKitServicing {
    var énergieKcal: Double = 320
    func requestAuthorization() async {}
    func énergieActiveDuJour() async -> Double { énergieKcal }
    func écrireEau(ml: Int, date: Date) async -> UUID? { nil }
    func supprimerEau(uuid: UUID?, ml: Int, date: Date) async {}
    func prisesEauExternes(depuis date: Date) async -> [PriseEauExterne] { [] }
    func dernierWorkoutTerminé() async -> Date? { nil }
    var séances: [SéancePassée] = []
    func séancesPassées(depuis date: Date) async -> [SéancePassée] { séances }
    var périodesSommeilMock: [PériodeSommeil] = []
    func périodesSommeil(depuis date: Date) async -> [PériodeSommeil] { périodesSommeilMock }
    func supprimerToutesNosPrisesEau() async {}
    func observerEnArrièrePlan(_ surChangement: @escaping @Sendable (ChangementSanté) async -> Void) {}
}

struct MockWeatherService: WeatherServicing {
    var snapshot: WeatherSnapshot? = WeatherSnapshot(apparentTemperatureC: 33)
    /// Par défaut : demain plus chaud que le seuil de confort, pour voir la carte « tendance » en preview.
    var prévision: [PrévisionJour]? = [
        PrévisionJour(date: Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now,
                     apparentTemperatureC: 34),
        PrévisionJour(date: Calendar.current.date(byAdding: .day, value: 2, to: .now) ?? .now,
                     apparentTemperatureC: 29),
        PrévisionJour(date: Calendar.current.date(byAdding: .day, value: 3, to: .now) ?? .now,
                     apparentTemperatureC: 22),
    ]
    func météoDuJour(latitude: Double, longitude: Double) async -> WeatherSnapshot? { snapshot }
    func prévisionTroisJours(latitude: Double, longitude: Double) async -> [PrévisionJour]? { prévision }
}

struct MockLocationService: LocationServicing {
    var coords: (latitude: Double, longitude: Double)? = (48.85, 2.35)
    func demanderAutorisation() async {}
    func coordonnéesActuelles() async -> (latitude: Double, longitude: Double)? { coords }
}

/// Mock du pont Watch : ne fait rien (previews, tests, appareils sans Watch).
struct MockWatchSync: WatchSyncing {
    func pousser(_ snapshot: WatchSyncSnapshot) -> Bool { true }
}

struct MockNotificationService: NotificationServicing {
    func requestAuthorization() async -> Bool { true }
    func autorisationAccordée() async -> Bool { true }
    func planifierRappels(objectifML: Int, consomméML: Int, muetAujourdhui: Bool, fenêtre: FenêtreÉveil) async {}
    func planifierRappelsAdaptatifs(auxHeures heures: [Date], minutesSuivantes: [Int], objectifML: Int,
                                    consomméML: Int, fenêtre: FenêtreÉveil) async {}
    func programmerBilanHebdomadaire() async {}
    func programmerBriefings(_ briefings: [BriefingProgrammé]) async {}
    func programmerRappelPostSéance() async {}
    func programmerSnooze() async {}
    func annulerTout() async {}
    func désactiverPourLaJournée() async {}
}

struct MockStoreService: StoreServicing {
    var statut: EntitlementStatus = .free
    var transactions: [ValiditéDroit.Transaction] = []
    func statutActuel() async -> EntitlementStatus { statut }
    func transactionsConnues() async -> [ValiditéDroit.Transaction] { transactions }
    func produits() async -> [StoreProduct] {
        [StoreProduct(id: StoreIDs.plusAnnual, kind: .annual, displayName: "Wello+ annuel",
                      displayPrice: "4,99 €", offreIntro: "Essai gratuit : 1 semaine"),
         StoreProduct(id: StoreIDs.plusLifetime, kind: .lifetime, displayName: "Wello+ à vie",
                      displayPrice: "12,99 €", offreIntro: nil)]
    }
    func acheter(_ productID: String) async throws -> PurchaseOutcome { .success }
    func restaurer() async -> EntitlementStatus { statut }
    func observerTransactions() -> AsyncStream<EntitlementStatus> {
        AsyncStream { $0.finish() }
    }
}
