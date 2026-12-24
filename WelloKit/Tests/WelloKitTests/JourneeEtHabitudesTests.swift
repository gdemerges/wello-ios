import Testing
import Foundation
@testable import WelloKit

private var cal: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Paris")!
    return c
}
private func date(_ jour: Int, _ h: Int, _ m: Int = 0) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 12, day: jour, hour: h, minute: m))!
}

@Suite struct JournéeRégléeTests {
    @Test func horairesHorsBornesRamenés() {
        #expect(FenêtreÉveil.réglée(réveilMin: 0, coucherMin: 2000) == FenêtreÉveil(réveilMin: 180, coucherMin: 1435))
        // Réveil tardif : le coucher suit, la journée garde au moins six heures.
        #expect(FenêtreÉveil.réglée(réveilMin: 14 * 60, coucherMin: 18 * 60).coucherMin == 20 * 60)
        #expect(FenêtreÉveil.réglée([540]) == nil)
        #expect(FenêtreÉveil.réglée(nil) == nil)
    }

    @Test func rappelsFixesSuiventLaJournée() {
        #expect(RappelsFixes.minutes(.défaut) == [14 * 60, 17 * 60])
        for réveil in FenêtreÉveil.réveilsRéglables {
            let f = FenêtreÉveil.réglée(réveilMin: réveil, coucherMin: 0)
            #expect(RappelsFixes.minutes(f).allSatisfy { $0 > f.réveilMin && $0 < f.coucherMin })
        }
    }

    @Test func coucheTardGardeUnPlanLeSoir() {
        let tard = FenêtreÉveil.réglée(réveilMin: 9 * 60, coucherMin: 23 * 60 + 55)
        let soir = date(10, 21)
        #expect(PlanDuJour(objectifML: 2000, consomméML: 1400, maintenant: soir, calendar: cal).prises.isEmpty)
        let plan = PlanDuJour(objectifML: 2000, consomméML: 1400, maintenant: soir, fenêtre: tard, calendar: cal)
        #expect(plan.suffisant)
        #expect(plan.prises.allSatisfy { $0.date <= date(10, 22, 55) })
    }

    @Test func rappelPostSéanceSuitLaJournée() {
        let tard = FenêtreÉveil.réglée(réveilMin: 9 * 60, coucherMin: 23 * 60)
        func opportun(_ f: FenêtreÉveil, _ d: Date) -> Bool {
            RappelPostSéance.estOpportun(maintenant: d, coupéAujourdhui: false, objectifAtteint: false,
                                         fenêtre: f, calendar: cal)
        }
        #expect(!opportun(.défaut, date(10, 22)))
        #expect(opportun(tard, date(10, 22)))
        #expect(!opportun(tard, date(10, 8)))
    }

    @Test func sauvegardeCompatible() throws {
        func fichier(_ journée: [Int]?) throws -> Data {
            var p = Sauvegarde.Profil(rappels: true, sexe: "homme", étatPhysio: nil, lithiase: false, bonusRénal: 500,
                                      montantsRapides: [150, 250, 500], sensibilitéEffort: 1, sensibilitéChaleur: 1,
                                      ajustement: 0, utilisePoids: false, poidsKg: 70)
            p.journée = journée
            return try Sauvegarde(crééeLe: .now, profil: p, prises: [], jours: [], coefficients: [:]).encoder()
        }
        // Sans réglage, le fichier est identique à celui des versions précédentes.
        #expect(!String(decoding: try fichier(nil), as: UTF8.self).contains("journée"))
        #expect(try Sauvegarde.décoder(fichier(nil)).profil?.journée == nil)
        #expect(try Sauvegarde.décoder(fichier([540, 1400])).profil?.journée == [540, 1400])
        #expect(try Sauvegarde.décoder(fichier([-5, 9000])).profil?.journée == [180, 1435])
        #expect(try Sauvegarde.décoder(fichier([540])).profil?.journée == nil)
    }
}

@Suite struct BoissonsHabituellesTests {
    private typealias Prise = (boisson: DrinkType, ml: Int, date: Date)
    private func chaqueJour(_ b: DrinkType, _ ml: Int, _ h: Int, jours: ClosedRange<Int> = 10...14) -> [Prise] {
        jours.map { (b, ml, date($0, h)) }
    }
    private func repérer(_ p: [Prise], eauSeule: Bool = false, à d: Date = date(15, 8), max n: Int = 3) -> [BoissonHabituelle] {
        BoissonsHabituelles.repérer(p, montantsEau: [150, 250, 500], eauSeule: eauSeule, maintenant: d, max: n, calendar: cal)
    }

    @Test func habitudeSurTroisJoursDistincts() {
        #expect(repérer(chaqueJour(.coffee, 120, 8)) == [BoissonHabituelle(boisson: .coffee, ml: 120)])
        #expect(repérer(chaqueJour(.coffee, 120, 8, jours: 13...14)).isEmpty)
        #expect(repérer((8...12).map { (.coffee, 120, date(14, $0)) }).isEmpty)   // cinq cafés, un seul jour
    }

    @Test func eauDesBoutonsEtAlcoolExclus() {
        let p = chaqueJour(.water, 250, 8) + chaqueJour(.water, 330, 8) + chaqueJour(.beer, 250, 8) + chaqueJour(.wine, 120, 8)
        #expect(repérer(p) == [BoissonHabituelle(boisson: .water, ml: 330)])
    }

    @Test func gratuitNeProposeQueDeLEau() {
        let p = chaqueJour(.coffee, 120, 8) + chaqueJour(.water, 330, 8)
        #expect(repérer(p, eauSeule: true) == [BoissonHabituelle(boisson: .water, ml: 330)])
    }

    @Test func heureDuJourDépartage() {
        let p = chaqueJour(.coffee, 120, 8) + chaqueJour(.herbalTea, 200, 21)
        #expect(repérer(p, max: 1).first?.boisson == .coffee)
        #expect(repérer(p, à: date(15, 21), max: 1).first?.boisson == .herbalTea)
        #expect(repérer(p) == repérer(p, à: date(15, 21)))   // mêmes boissons : l'ordre ne bouge pas
    }

    @Test func habitudeAbandonnéeOubliée() {
        let vieilles: [Prise] = (0..<5).map { (.coffee, 120, date(15, 8).addingTimeInterval(-86_400 * Double(40 + $0))) }
        #expect(repérer(vieilles).isEmpty)
    }
}
