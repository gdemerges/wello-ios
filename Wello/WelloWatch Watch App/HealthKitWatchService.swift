import Foundation
import HealthKit

/// Lecture HealthKit minimale côté Watch : énergie des séances du jour (pour le recalcul autonome de
/// l'objectif). Dégrade à 0 si indisponible/refusé. L'écriture de l'eau reste côté iPhone.
final class HealthKitWatchService: @unchecked Sendable {
    private let store = HKHealthStore()
    private let workoutType = HKObjectType.workoutType()
    private let energyType = HKQuantityType(.activeEnergyBurned)

    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        try? await store.requestAuthorization(toShare: [], read: [workoutType, energyType])
    }

    /// Énergie active (kcal) des **séances** du jour — même règle que `HealthKitService` sur l'iPhone :
    /// en comptant toute l'énergie active de la journée, la montre affichait un objectif plus élevé.
    func énergieActiveDuJour() async -> Double {
        guard HKHealthStore.isHealthDataAvailable() else { return 0 }
        let début = Calendar.current.startOfDay(for: .now)
        let prédicat = HKQuery.predicateForSamples(withStart: début, end: .now)
        let séances: [HKWorkout] = await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: workoutType, predicate: prédicat,
                                  limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                cont.resume(returning: (samples as? [HKWorkout]) ?? [])
            }
            store.execute(q)
        }
        // Séance sans énergie enregistrée : ~7 kcal/min (intensité modérée).
        return séances.reduce(0) { somme, w in
            somme + (w.statistics(for: energyType)?.sumQuantity()?.doubleValue(for: .kilocalorie())
                     ?? w.duration / 60 * 7)
        }
    }
}
