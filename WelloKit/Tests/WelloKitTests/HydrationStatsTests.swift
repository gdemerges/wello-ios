import Foundation
import Testing
@testable import WelloKit

@Suite("HydrationStats")
struct HydrationStatsTests {

    private func jour(_ bu: Int, _ obj: Int) -> DailyTotal { DailyTotal(consumedML: bu, goalML: obj) }

    private let fin = Date(timeIntervalSince1970: 1_700_000_000)
    /// Date des totaux (récent → ancien) à partir d'hier, aux décalages donnés (contigus par défaut).
    private func dater(_ jours: [DailyTotal], décalages: [Int]? = nil) -> [DatedTotal] {
        zip(jours, décalages ?? Array(1...max(1, jours.count))).map {
            DatedTotal(date: Calendar.current.date(byAdding: .day, value: -$1, to: fin)!, total: $0)
        }
    }
    private let atteint = DailyTotal(consumedML: 2000, goalML: 2000)
    private let raté = DailyTotal(consumedML: 500, goalML: 2000)

    @Test("Série : un jour sans donnée l'interrompt")
    func sérieTrou() {
        let jours = dater([atteint, atteint, atteint, atteint, atteint], décalages: [1, 2, 9, 10, 11])
        #expect(HydrationStats.currentStreak(jours, aujourdhui: fin) == 2)
        #expect(HydrationStats.bestStreak(jours) == 3)
        #expect(HydrationStats.bestStreak(jours.reversed()) == 3)
    }

    @Test("Série : aujourd'hui compte s'il est atteint, n'abîme rien sinon")
    func sérieAujourdhui() {
        #expect(HydrationStats.currentStreak(dater([atteint, atteint], décalages: [0, 1]), aujourdhui: fin) == 2)
        #expect(HydrationStats.currentStreak(dater([raté, atteint], décalages: [0, 1]), aujourdhui: fin) == 1)
        #expect(HydrationStats.currentStreak(dater([atteint], décalages: [2]), aujourdhui: fin) == 0)
    }

    @Test("Jours révolus : la journée en cours attend d'être atteinte")
    func joursRévolus() {
        let matin = dater([raté, atteint], décalages: [0, 1])
        #expect(HydrationStats.joursRévolus(matin, aujourdhui: fin) == [atteint])
        #expect(HydrationStats.joursRévolus(dater([atteint, raté], décalages: [0, 1]), aujourdhui: fin).count == 2)
        #expect(HydrationStats.joursRévolus(dater([raté], décalages: [0]), aujourdhui: fin) == [raté])
    }

    @Test("Série : jours atteints consécutifs depuis le plus récent")
    func sérieNominale() {
        // récent → ancien : atteint, atteint, raté, atteint
        let days = [jour(2600, 2500), jour(2500, 2500), jour(1000, 2500), jour(3000, 2500)]
        #expect(HydrationStats.currentStreak(dater(days), aujourdhui: fin) == 2)
    }

    @Test("Série : tous atteints")
    func sérieComplète() {
        let days = [jour(2600, 2500), jour(2700, 2500), jour(2500, 2500)]
        #expect(HydrationStats.currentStreak(dater(days), aujourdhui: fin) == 3)
    }

    @Test("Série : le jour le plus récent raté → 0")
    func sérieRompue() {
        let days = [jour(1000, 2500), jour(2600, 2500)]
        #expect(HydrationStats.currentStreak(dater(days), aujourdhui: fin) == 0)
    }

    @Test("Série : liste vide → 0")
    func sérieVide() {
        #expect(HydrationStats.currentStreak(dater([]), aujourdhui: fin) == 0)
    }

    @Test("Moyenne sur les N derniers jours")
    func moyenne() {
        let days = [jour(3000, 2500), jour(2000, 2500), jour(1000, 2500), jour(4000, 2500)]
        #expect(HydrationStats.averageConsumed(days, lastN: 3) == 2000)   // (3000+2000+1000)/3
        #expect(HydrationStats.averageConsumed(days, lastN: 10) == 2500)  // (3000+2000+1000+4000)/4
        #expect(HydrationStats.averageConsumed([], lastN: 7) == 0)
    }

    @Test("reachRate : liste vide → 0")
    func tauxVide() {
        #expect(HydrationStats.reachRate([]) == 0)
    }

    @Test("reachRate : 3 jours atteints sur 4 → 0.75")
    func tauxPartiel() {
        let days = [jour(2600, 2500), jour(1000, 2500), jour(2500, 2500), jour(3000, 2500)]
        #expect(HydrationStats.reachRate(days) == 0.75)
    }

    @Test("reachRate : tous atteints → 1.0")
    func tauxComplet() {
        let days = [jour(2600, 2500), jour(2700, 2500)]
        #expect(HydrationStats.reachRate(days) == 1.0)
    }

    @Test("bestStreak : liste vide → 0")
    func recordVide() {
        #expect(HydrationStats.bestStreak(dater([])) == 0)
    }

    @Test("bestStreak : record au milieu d'une séquence")
    func recordMilieu() {
        // ✓ ✗ ✓ ✓ ✓ ✗ ✓  → record = 3
        let days = [jour(2600, 2500), jour(1000, 2500), jour(2600, 2500), jour(2600, 2500),
                    jour(2600, 2500), jour(1000, 2500), jour(2600, 2500)]
        #expect(HydrationStats.bestStreak(dater(days)) == 3)
    }

    @Test("bestStreak : tous atteints → n")
    func recordComplet() {
        let days = [jour(2600, 2500), jour(2700, 2500), jour(2800, 2500)]
        #expect(HydrationStats.bestStreak(dater(days)) == 3)
    }

    @Test("DayPeriod.from : bornes des tranches")
    func tranchesHoraires() {
        #expect(DayPeriod.from(hour: 0) == .nuit)
        #expect(DayPeriod.from(hour: 5) == .nuit)
        #expect(DayPeriod.from(hour: 6) == .matin)
        #expect(DayPeriod.from(hour: 10) == .matin)
        #expect(DayPeriod.from(hour: 11) == .midi)
        #expect(DayPeriod.from(hour: 13) == .midi)
        #expect(DayPeriod.from(hour: 14) == .apresMidi)
        #expect(DayPeriod.from(hour: 17) == .apresMidi)
        #expect(DayPeriod.from(hour: 18) == .soiree)
        #expect(DayPeriod.from(hour: 22) == .soiree)
        #expect(DayPeriod.from(hour: 23) == .nuit)
    }

    @Test("hydrationByPeriod : renvoie toujours 5 tranches dans l'ordre canonique")
    func répartitionOrdre() {
        let r = HydrationStats.hydrationByPeriod([])
        #expect(r.map(\.period) == [.matin, .midi, .apresMidi, .soiree, .nuit])
        #expect(r.allSatisfy { $0.ml == 0 })
    }

    @Test("periodGoal : somme consommé et objectif sur la période")
    func periodGoalSomme() {
        let days = [jour(3000, 2500), jour(1000, 2500), jour(500, 2000)]
        let p = HydrationStats.periodGoal(days)
        #expect(p.consumedML == 4500)
        #expect(p.goalML == 7000)
        #expect(p.daysCounted == 3)
    }

    @Test("periodGoal : liste vide → tout à 0, progress à 0")
    func periodGoalVide() {
        let p = HydrationStats.periodGoal([])
        #expect(p.consumedML == 0)
        #expect(p.goalML == 0)
        #expect(p.daysCounted == 0)
        #expect(p.progress == 0)
    }

    @Test("periodGoal : progress plafonné à 1 même si le consommé dépasse l'objectif")
    func periodGoalPlafond() {
        let p = HydrationStats.periodGoal([jour(9000, 2500)])
        #expect(p.progress == 1)
    }

    @Test("periodGoal : progress proportionnel sous le plafond")
    func periodGoalProportionnel() {
        let p = HydrationStats.periodGoal([jour(1000, 2000), jour(1000, 2000)])
        #expect(p.progress == 0.5)
    }

    @Test("hydrationByPeriod : agrège les ml par tranche")
    func répartitionSomme() {
        let entries: [(hour: Int, ml: Int)] = [
            (8, 250), (9, 250),   // matin = 500
            (13, 300),            // midi = 300
            (20, 500),            // soirée = 500
        ]
        let r = HydrationStats.hydrationByPeriod(entries)
        let parTranche = Dictionary(uniqueKeysWithValues: r.map { ($0.period, $0.ml) })
        #expect(parTranche[.matin] == 500)
        #expect(parTranche[.midi] == 300)
        #expect(parTranche[.apresMidi] == 0)
        #expect(parTranche[.soiree] == 500)
        #expect(parTranche[.nuit] == 0)
    }

    /// `semaines` semaines où tous les jours sont à 90 %, sauf le samedi.
    private func semaines(_ n: Int, samedi: Int) -> [DatedTotal] {
        let cal = Calendar.current
        let lundi = cal.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        return (0..<n * 7).map { i in
            let d = cal.date(byAdding: .day, value: i, to: lundi)!
            let samediOuPas = cal.component(.weekday, from: d) == 7
            return DatedTotal(date: d, total: DailyTotal(consumedML: samediOuPas ? samedi : 1800, goalML: 2000))
        }
    }

    @Test("jourFaible : repère le jour qui décroche, se tait dans le bruit ou sans recul")
    func jourFaible() {
        let f = HydrationStats.jourFaible(semaines(4, samedi: 1000))
        #expect(f?.weekday == 7)
        #expect(f?.taux == 0.5)
        #expect(HydrationStats.jourFaible(semaines(4, samedi: 1700)) == nil)
        #expect(HydrationStats.jourFaible(semaines(2, samedi: 1000)) == nil)
        #expect(HydrationStats.jourFaible([]) == nil)
    }
}
