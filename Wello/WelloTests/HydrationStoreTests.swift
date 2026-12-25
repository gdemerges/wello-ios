//
//  HydrationStoreTests.swift
//  WelloTests
//
//  Tests d'intégration de l'orchestrateur `HydrationStore` (cible app, SwiftData) : ce que
//  `swift test` sur WelloKit ne couvre pas (calcul pur testé là-bas). Ici on branche le store
//  sur un conteneur SwiftData en mémoire + les mocks de services, et on vérifie le câblage réel :
//  calcul + upsert de l'objectif, comptage du consommé, coefficients, annulation, déduplication
//  des imports HealthKit / prises Watch, et pierres tombales.
//
//  Nécessite la cible « WelloTests » (Unit Testing Bundle, hôte = app). Lancé par Cmd+U dans
//  Xcode et par le job `xcodebuild test` de la CI.
//

import Testing
import Foundation
import SwiftData
import UIKit
import WelloKit
@testable import Wello

@MainActor
struct HydrationStoreTests {

    // MARK: Fabriques

    /// Conteneur SwiftData vierge, 100 % en mémoire (isolé, jetable).
    private func contexteVierge() -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: UserProfile.self, DailyGoal.self, HydrationLog.self,
                                            configurations: config)
        return ModelContext(container)
    }

    private func store(_ ctx: ModelContext,
                       healthKit: HealthKitServicing = MockHealthKitService(),
                       weather: WeatherServicing = MockWeatherService(),
                       notifications: NotificationServicing = MockNotificationService(),
                       watchSync: WatchSyncing = MockWatchSync(),
                       défauts: UserDefaults? = nil,
                       adaptatif: Bool = false) -> HydrationStore {
        HydrationStore(modelContext: ctx, healthKit: healthKit, weather: weather,
                       location: MockLocationService(), notifications: notifications,
                       watchSync: watchSync,
                       // Suite jetable : les caches (météo…) ne fuient pas d'un test à l'autre.
                       défauts: défauts ?? UserDefaults(suiteName: "tests.\(UUID().uuidString)")!,
                       rappelsAdaptatifsDébloqués: { adaptatif })
    }

    /// Store dont l'objectif ne dépend que de la base EFSA (activité 0, pas de météo) → déterministe.
    private func storeBaseSeule(_ ctx: ModelContext, sexe: BiologicalSex) -> HydrationStore {
        var hk = MockHealthKitService(); hk.énergieKcal = 0
        var w = MockWeatherService(); w.snapshot = nil
        let s = store(ctx, healthKit: hk, weather: w)
        s.profilCourant().sexe = sexe
        return s
    }

    private func logs(_ ctx: ModelContext) -> [HydrationLog] {
        (try? ctx.fetch(FetchDescriptor<HydrationLog>())) ?? []
    }

    // MARK: Objectif

    @Test func aucunObjectifSansSexe() async {
        let ctx = contexteVierge()
        let s = store(ctx)                       // profil créé sans sexe
        await s.refreshToday(force: true)
        #expect(s.breakdown == nil)
    }

    @Test func objectifBaseHomme() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        await s.refreshToday(force: true)
        #expect(s.breakdown?.baseML == 2000)
        #expect(s.breakdown?.totalML == 2000)

        // L'objectif est persisté en un unique DailyGoal du jour.
        let goals = (try? ctx.fetch(FetchDescriptor<DailyGoal>())) ?? []
        #expect(goals.count == 1)
        #expect(goals.first?.totalML == 2000)
    }

    @Test func objectifIntègreActivitéEtMétéo() async {
        let ctx = contexteVierge()
        var hk = MockHealthKitService(); hk.énergieKcal = 300          // +300 ml (1 ml/kcal)
        var w = MockWeatherService()
        w.snapshot = WeatherSnapshot(apparentTemperatureC: 33)         // (33-27)*50 = +300 ml
        let s = store(ctx, healthKit: hk, weather: w)
        s.profilCourant().sexe = .homme
        await s.refreshToday(force: true)
        #expect(s.breakdown?.activityBonusML == 300)
        #expect(s.breakdown?.weatherBonusML == 300)
        #expect(s.breakdown?.totalML == 2600)
    }

    @Test func refreshRéécritLeMêmeDailyGoal() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        await s.refreshToday(force: true)
        await s.refreshToday(force: true)                             // un 2ᵉ calcul le même jour
        let goals = (try? ctx.fetch(FetchDescriptor<DailyGoal>())) ?? []
        #expect(goals.count == 1)                                     // upsert, pas d'insertion en double
    }

    // MARK: Consommé

    @Test func consomméSommeLesPrises() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        await s.log(ml: 250)
        await s.log(ml: 300)
        #expect(s.consomméAujourdhui == 550)
    }

    @Test func consomméAppliqueLeCoefficient() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        await s.log(ml: 200, drink: .coffee, coefficient: 0.8)        // 200 × 0,8 = 160 ml effectifs
        #expect(s.consomméAujourdhui == 160)
    }

    @Test func consomméNeDescendJamaisSousZéro() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        await s.log(ml: 100, drink: .spirits, coefficient: -0.5)      // effectif -50 → borné à 0
        #expect(s.consomméAujourdhui == 0)
    }

    @Test func annulerRetireLaDernièrePrise() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        await s.log(ml: 250)
        await s.log(ml: 500)
        await s.annulerDernièrePrise()
        #expect(s.consomméAujourdhui == 250)
        #expect(logs(ctx).count == 1)
    }

    // MARK: Rattrapage et correction

    private func jourPassé(_ ctx: ModelContext) -> Date {
        let cal = Calendar.current
        let hier = cal.startOfDay(for: cal.date(byAdding: .day, value: -1, to: .now)!)
        ctx.insert(DailyGoal(date: hier, baseML: 2000, activityBonusML: 0, weatherBonusML: 0, totalML: 2000))
        return hier
    }

    /// Un verre oublié hier compte pour hier, relève la série, et ne touche pas à aujourd'hui.
    @Test func rattraperUnePriseDHier() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        let hier = jourPassé(ctx)
        await s.log(ml: 2000, date: hier.addingTimeInterval(43_200))
        #expect(goal(ctx, hier)?.consumedML == 2000)
        #expect(s.consomméAujourdhui == 0)
        #expect(s.sérieCourante == 1)
    }

    @Test func unePriseNEstJamaisDansLeFutur() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        await s.log(ml: 250, date: .now.addingTimeInterval(7200))
        #expect((logs(ctx).first?.loggedAt ?? .distantFuture) <= .now)
    }

    /// « Annuler » vise la dernière saisie, même si son heure précède celle d'une autre prise.
    @Test func annulerViseLeRattrapageQuiVientDÊtreSaisi() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        await s.log(ml: 500)
        await s.log(ml: 250, date: Calendar.current.startOfDay(for: .now))
        await s.annulerDernièrePrise()
        #expect(logs(ctx).map(\.amountML) == [500])
    }

    @Test func corrigerRemplaceLÉchantillonSanté() async {
        let ctx = contexteVierge()
        let hk = HKEspion()
        let s = store(ctx, healthKit: hk)
        s.profilCourant().sexe = .homme
        await s.log(ml: 250)
        let prise = logs(ctx)[0]
        let ancien = prise.healthSampleUUID
        await s.modifier(prise, ml: 400, drink: .water, coefficient: 1, date: prise.loggedAt)
        #expect(s.consomméAujourdhui == 400)
        #expect(goal(ctx)?.consumedML == 400)
        #expect(hk.écrits == [250, 400])
        #expect(hk.supprimés == [ancien].compactMap { $0 })
        #expect(prise.healthSampleUUID != nil && prise.healthSampleUUID != ancien)
        // Rien de changé : Santé n'est pas sollicitée.
        await s.modifier(prise, ml: 400, drink: .water, coefficient: 1, date: prise.loggedAt)
        #expect(hk.écrits.count == 2)
    }

    /// Correction pendant que l'écriture d'origine est en cours : un seul échantillon doit survivre.
    @Test func corrigerPendantLÉcritureNeLaissePasDeDoublon() async {
        let ctx = contexteVierge()
        let hk = HKEspion()
        let s = store(ctx, healthKit: hk)
        s.profilCourant().sexe = .homme
        hk.pendantÉcriture = {
            hk.pendantÉcriture = nil
            let prise = self.logs(ctx)[0]
            await s.modifier(prise, ml: 400, drink: .water, coefficient: 1, date: prise.loggedAt)
        }
        await s.log(ml: 250)
        #expect(hk.écrits == [250, 400])
        #expect(hk.supprimés.count == 1)
        #expect(logs(ctx).first?.healthSampleUUID != nil)
        #expect(hk.supprimés.first != logs(ctx).first?.healthSampleUUID)
    }

    @Test func unImportDeSantéNeSeCorrigePas() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        let importée = HydrationLog(amountML: 200, source: "healthkit", healthKitUUID: UUID())
        ctx.insert(importée)
        await s.modifier(importée, ml: 900, drink: .water, coefficient: 1, date: .now)
        #expect(importée.amountML == 200)
    }

    // MARK: Déduplication

    /// Mock HealthKit qui expose des prises « externes » configurables (imports d'autres apps/Watch).
    private struct HKExternes: HealthKitServicing {
        var externes: [PriseEauExterne] = []
        var séances: [SéancePassée] = []
        func requestAuthorization() async {}
        func énergieActiveDuJour() async -> Double { 0 }
        func écrireEau(ml: Int, date: Date) async -> UUID? { nil }
        func supprimerEau(uuid: UUID?, ml: Int, date: Date) async {}
        func prisesEauExternes(depuis date: Date) async -> [PriseEauExterne] { externes }
        func dernierWorkoutTerminé() async -> Date? { nil }
        func séancesPassées(depuis date: Date) async -> [SéancePassée] { séances }
        func périodesSommeil(depuis date: Date) async -> [PériodeSommeil] { [] }
        func supprimerToutesNosPrisesEau() async {}
        func observerEnArrièrePlan(_ surChangement: @escaping @Sendable (ChangementSanté) async -> Void) {}
    }

    @Test func importHealthKitDédupliquéParUUID() async {
        let ctx = contexteVierge()
        let id = UUID()
        var w = MockWeatherService(); w.snapshot = nil
        let hk = HKExternes(externes: [PriseEauExterne(id: id, ml: 200, date: .now)])
        let s = store(ctx, healthKit: hk, weather: w)
        s.profilCourant().sexe = .homme

        await s.refreshToday(force: true)
        #expect(logs(ctx).count == 1)
        #expect(logs(ctx).first?.healthKitUUID == id)

        await s.refreshToday(force: true)                            // même échantillon → pas de doublon
        #expect(logs(ctx).count == 1)
    }

    @Test func priseWatchDédupliquéeParWatchUUID() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        let prise = PriseWatch(id: UUID(), amountML: 250, loggedAt: .now)
        await s.enregistrerPriseDistante(prise)
        await s.enregistrerPriseDistante(prise)                      // même id → une seule prise
        let watchLogs = logs(ctx).filter { $0.watchUUID != nil }
        #expect(watchLogs.count == 1)
        #expect(s.consomméAujourdhui == 250)
    }

    @Test func supprimerUnImportPoseUnePierreTombale() async {
        let ctx = contexteVierge()
        let id = UUID()
        var w = MockWeatherService(); w.snapshot = nil
        let hk = HKExternes(externes: [PriseEauExterne(id: id, ml: 200, date: .now)])
        let s = store(ctx, healthKit: hk, weather: w)
        s.profilCourant().sexe = .homme

        await s.refreshToday(force: true)
        #expect(logs(ctx).count == 1)

        // On supprime l'import, puis on re-rafraîchit : il ne doit PAS ressusciter le même jour.
        if let importé = logs(ctx).first { await s.supprimer(importé) }
        #expect(logs(ctx).isEmpty)
        await s.refreshToday(force: true)
        #expect(logs(ctx).isEmpty)
    }

    // MARK: Consommé dénormalisé sur le jour

    private func goal(_ ctx: ModelContext, _ jour: Date = .now) -> DailyGoal? {
        let début = Calendar.current.startOfDay(for: jour)
        return try? ctx.fetch(FetchDescriptor<DailyGoal>(predicate: #Predicate { $0.date == début })).first
    }

    /// L'historique et les analyses lisent `DailyGoal.consumedML` au lieu de réagréger les prises :
    /// la colonne doit suivre chaque mutation, sinon les écrans affichent un « bu » périmé.
    @Test func leJourPorteSonConsommé() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        await s.refreshToday(force: true)
        #expect(goal(ctx)?.consumedML == 0)

        await s.log(ml: 250)
        await s.log(ml: 300)
        #expect(goal(ctx)?.consumedML == 550)

        await s.annulerDernièrePrise()
        #expect(goal(ctx)?.consumedML == 250)
    }

    /// Une prise supprimée depuis le détail d'un jour **passé** doit resynchroniser ce jour-là,
    /// pas seulement aujourd'hui.
    @Test func supprimerUnePriseDHierResynchroniseHier() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        let hier = Calendar.current.startOfDay(
            for: Calendar.current.date(byAdding: .day, value: -1, to: .now)!)
        ctx.insert(DailyGoal(date: hier, baseML: 2000, activityBonusML: 0, weatherBonusML: 0,
                             totalML: 2000, consumedML: 800))
        let prise = HydrationLog(amountML: 800, loggedAt: hier.addingTimeInterval(3600))
        ctx.insert(prise)

        await s.supprimer(prise)
        #expect(goal(ctx, hier)?.consumedML == 0)
    }

    /// Le consommé mémoïsé est amorcé depuis le store à la construction (prises déjà en base
    /// avant le premier `refreshToday`, ex. écrites par le widget pendant que l'app était fermée).
    @Test func consomméAmorcéÀLaConstruction() async {
        let ctx = contexteVierge()
        ctx.insert(HydrationLog(amountML: 400))
        let s = storeBaseSeule(ctx, sexe: .homme)
        #expect(s.consomméAujourdhui == 400)
    }

    // MARK: Objectif provisoire

    /// Premier lancement du jour : un objectif existe avant toute réponse de Santé ou de la météo.
    @Test func uneprisePoseUnObjectifProvisoire() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        await s.log(ml: 250)                                         // aucun refreshToday
        #expect(s.breakdown?.totalML == 2000)
        #expect(goal(ctx)?.consumedML == 250)
    }

    /// Hors de l'app, l'objectif repart du socle du dernier jour, sans ses bonus du moment.
    @Test func objectifProvisoireSansBonusDeLaVeille() {
        let ctx = contexteVierge()
        let jour = Calendar.current.startOfDay(for: .now)
        #expect(DailyGoal.provisoire(pour: jour, dans: ctx) == nil)
        ctx.insert(DailyGoal(date: Calendar.current.date(byAdding: .day, value: -1, to: jour)!,
                             baseML: 1600, activityBonusML: 400, weatherBonusML: 300,
                             lifeStageBonusML: 700, totalML: 3000, consumedML: 2500))
        let p = DailyGoal.provisoire(pour: jour, dans: ctx)
        #expect(p?.totalML == 2300)
        #expect(p?.consumedML == 0)
    }

    // MARK: Écriture dans Santé

    /// HealthKit espion : compte les écritures et les suppressions.
    private final class HKEspion: HealthKitServicing, @unchecked Sendable {
        var écrits: [Int] = []
        var séances: [SéancePassée] = []
        var finSéance: Date?
        var supprimés: [UUID] = []
        var pendantÉcriture: (@MainActor () async -> Void)?
        func requestAuthorization() async {}
        func énergieActiveDuJour() async -> Double { 0 }
        func écrireEau(ml: Int, date: Date) async -> UUID? {
            écrits.append(ml)
            await pendantÉcriture?()
            return UUID()
        }
        func supprimerEau(uuid: UUID?, ml: Int, date: Date) async { if let uuid { supprimés.append(uuid) } }
        func prisesEauExternes(depuis date: Date) async -> [PriseEauExterne] { [] }
        func dernierWorkoutTerminé() async -> Date? { finSéance }
        func séancesPassées(depuis date: Date) async -> [SéancePassée] { séances }
        func périodesSommeil(depuis date: Date) async -> [PériodeSommeil] { [] }
        func supprimerToutesNosPrisesEau() async {}
        func observerEnArrièrePlan(_ surChangement: @escaping @Sendable (ChangementSanté) async -> Void) {}
    }

    @Test func priseDuWidgetÉcriteUneSeuleFoisDansSanté() async {
        let ctx = contexteVierge()
        ctx.insert(HydrationLog(amountML: 250, source: "widget"))
        ctx.insert(HydrationLog(amountML: 500, source: "app"))       // ancienne prise : déjà écrite
        let hk = HKEspion()
        let s = store(ctx, healthKit: hk)
        s.profilCourant().sexe = .homme
        await s.refreshToday(force: true)
        await s.refreshToday(force: true)
        #expect(hk.écrits == [250])
    }

    @Test func annulerPendantLÉcritureNeLaissePasDOrphelin() async {
        let ctx = contexteVierge()
        let hk = HKEspion()
        let s = store(ctx, healthKit: hk)
        s.profilCourant().sexe = .homme
        hk.pendantÉcriture = { await s.annulerDernièrePrise(); try? ctx.save() }
        await s.log(ml: 250)
        #expect(logs(ctx).isEmpty)
        #expect(hk.supprimés.count == 1)
    }

    // MARK: Rappels

    private final class NotifsEspion: NotificationServicing, @unchecked Sendable {
        var muets: [Bool] = []
        var fenêtres: [FenêtreÉveil] = []
        var consommés: [Int] = []
        var briefings: [BriefingProgrammé] = []
        var postSéance = 0
        func requestAuthorization() async -> Bool { true }
        func autorisationAccordée() async -> Bool { true }
        func planifierRappels(objectifML: Int, consomméML: Int, muetAujourdhui: Bool, fenêtre: FenêtreÉveil) async {
            muets.append(muetAujourdhui); fenêtres.append(fenêtre); consommés.append(consomméML)
        }
        func planifierRappelsAdaptatifs(auxHeures heures: [Date], minutesSuivantes: [Int], objectifML: Int,
                                        consomméML: Int, fenêtre: FenêtreÉveil) async {}
        func programmerBilanHebdomadaire() async {}
        func programmerBriefings(_ b: [BriefingProgrammé]) async { briefings = b }
        func programmerRappelPostSéance() async { postSéance += 1 }
        func programmerSnooze() async {}
        func annulerTout() async {}
        func désactiverPourLaJournée() async {}
    }

    /// Couper « pour aujourd'hui » ne doit pas éteindre les rappels des jours suivants.
    @Test func couperAujourdhuiReposeLesJoursSuivants() async {
        let ctx = contexteVierge()
        let notifs = NotifsEspion()
        let s = store(ctx, notifications: notifs)
        s.profilCourant().sexe = .homme
        await s.refreshToday(force: true)
        await s.couperRappelsAujourdhui()
        #expect(notifs.muets == [false, true])
    }

    /// Prise écrite dans la base par l'extension pendant que l'app dort : à son retour, les rappels
    /// doivent repartir du nouveau total, même dans la fenêtre de throttle.
    @Test func priseHorsAppReplanifieLesRappels() async {
        let ctx = contexteVierge()
        let notifs = NotifsEspion()
        let s = store(ctx, notifications: notifs)
        s.profilCourant().sexe = .homme
        await s.refreshToday(force: true)
        ctx.insert(HydrationLog(amountML: 900, source: "widget"))
        await s.refreshToday()
        #expect(notifs.consommés.last == 900)
    }

    @Test func priseDuWidgetPasseParLeStore() async throws {
        let ctx = contexteVierge()
        let notifs = NotifsEspion()
        let hk = HKEspion()
        let s = store(ctx, healthKit: hk, notifications: notifs)
        s.profilCourant().sexe = .homme
        #expect(try await s.enregistrerPriseExterne(ml: 250) == 250)
        #expect(hk.écrits == [250])
        #expect(notifs.consommés == [250])
        #expect(logs(ctx).first?.source == "widget")
    }

    @Test func rappelPostSéanceRespecteLaCoupure() async {
        let ctx = contexteVierge()
        let notifs = NotifsEspion()
        let hk = HKEspion()
        hk.finSéance = .now.addingTimeInterval(-60)
        let s = store(ctx, healthKit: hk, notifications: notifs)
        s.profilCourant().sexe = .homme
        await s.couperRappelsAujourdhui()
        await s.refreshToday(force: true)
        #expect(notifs.postSéance == 0)
    }

    // MARK: Briefing

    @Test func briefingProgramméLesJoursChaudsSeulement() async {
        for (adaptatif, attendus) in [(true, 2), (false, 0)] {       // prévision : 34, 29 et 22 °C
            let ctx = contexteVierge()
            let notifs = NotifsEspion()
            let s = store(ctx, healthKit: HKEspion(), notifications: notifs, adaptatif: adaptatif)
            s.profilCourant().sexe = .homme
            await s.refreshToday(force: true)
            // Celui d'aujourd'hui s'y ajoute si les tests tournent avant l'heure du réveil.
            #expect(notifs.briefings.filter { !Calendar.current.isDateInToday($0.date) }.count == attendus)
            #expect(s.briefing?.chaleurC == 33)
            if adaptatif {
                s.briefingActivé = false
                await s.log(ml: 100)
                try? await Task.sleep(for: .milliseconds(200))
                #expect(notifs.briefings.isEmpty)
            }
        }
    }

    @Test func matinsÀVenirAvantEtAprèsLeRéveil() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Paris")!
        func matins(_ h: Int) -> [Int] {
            let d = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: h))!
            return HydrationStore.matinsÀVenir(minute: 450, maintenant: d, calendar: cal).map { cal.component(.day, from: $0) }
        }
        #expect(matins(2) == [10, 11, 12, 13])       // réveil de nuit : le matin même est gardé
        #expect(matins(9) == [11, 12, 13])
    }

    // MARK: Sauvegarde

    @Test func restaurerAjouteSansDoublerNiSupprimer() async throws {
        let source = contexteVierge()
        let a = storeBaseSeule(source, sexe: .femme)
        a.profilCourant().quickAdd1 = 200
        await a.refreshToday(force: true)
        let hier = jourPassé(source)
        await a.log(ml: 300)
        await a.log(ml: 500, date: hier.addingTimeInterval(43_200))
        let fichier = try SauvegardeService.contenu(de: source, coefficients: ["coffee": 0.9]).encoder()

        let cible = contexteVierge()
        let b = storeBaseSeule(cible, sexe: .homme)
        await b.log(ml: 100)
        let s = try Sauvegarde.décoder(fichier)
        #expect(try await b.restaurer(s) == .init(prises: 2, jours: 1))   // aujourd'hui existe déjà
        #expect(b.consomméAujourdhui == 400)
        #expect(goal(cible, hier)?.consumedML == 500)
        #expect(b.profilCourant().sexe == .femme)
        #expect(b.profilCourant().quickAdds == [200, 250, 500])
        #expect(b.breakdown?.baseML == 1600)

        #expect(try await b.restaurer(s) == .init(prises: 0, jours: 0))
        #expect(logs(cible).count == 3)
    }

    // MARK: Journée d'éveil, habitudes, point du jour, raccourcis

    @Test func journéeRégléeSuivieConservéeEtEffacée() async throws {
        let ctx = contexteVierge()
        let d = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let notifs = NotifsEspion()
        let s = store(ctx, notifications: notifs, défauts: d)
        s.profilCourant().sexe = .homme
        await s.refreshToday(force: true)
        #expect(s.fenêtre == .défaut)

        let tard = FenêtreÉveil(réveilMin: 9 * 60, coucherMin: 23 * 60 + 30)
        s.réglerJournée(tard)
        #expect(s.fenêtre == tard)
        await s.refreshToday(force: true)
        #expect(notifs.fenêtres.last == tard)
        #expect(store(ctx, défauts: d).fenêtre == tard)            // relancée

        let fichier = try SauvegardeService.contenu(de: ctx, coefficients: [:], journée: s.journéeRéglée).encoder()
        await s.effacerHistorique(dansSantéAussi: false)
        #expect(s.fenêtre == tard)
        await s.effacerToutesLesDonnées(dansSantéAussi: false)
        #expect(s.fenêtre == .défaut)
        _ = try await s.restaurer(try Sauvegarde.décoder(fichier))
        #expect(s.fenêtre == tard)
        // Fichier sans horaires (version antérieure, Android) : le réglage en place reste.
        let sans = try SauvegardeService.contenu(de: ctx, coefficients: [:]).encoder()
        _ = try await s.restaurer(try Sauvegarde.décoder(sans))
        #expect(s.fenêtre == tard)
    }

    /// Le réglage prime sur la fenêtre apprise, et le retirer sans rappels actifs ne la laisse pas en place.
    @Test func journéeRégléePrimeSurLApprentissage() async {
        let ctx = contexteVierge()
        for j in 1...10 {
            for h in [8, 13, 19] {
                let jour = Calendar.current.date(byAdding: .day, value: -j, to: Calendar.current.startOfDay(for: .now))!
                ctx.insert(HydrationLog(amountML: 250, loggedAt: jour.addingTimeInterval(Double(h) * 3600)))
            }
        }
        let s = store(ctx, adaptatif: true)
        s.profilCourant().sexe = .homme
        await s.refreshToday(force: true)
        let apprise = s.fenêtre
        #expect(s.étatRappels.mode == .adaptatif)
        let réglée = FenêtreÉveil(réveilMin: 10 * 60, coucherMin: 23 * 60)
        s.réglerJournée(réglée)
        await s.refreshToday(force: true)
        #expect(s.fenêtre == réglée && réglée != apprise)
        s.profilCourant().remindersEnabled = false
        s.réglerJournée(nil)
        #expect(s.fenêtre == .défaut)
    }

    @Test func boissonsHabituellesSansLesImports() async {
        let ctx = contexteVierge()
        for j in 1...4 {
            let date = Date.now.addingTimeInterval(-86_400 * Double(j))
            ctx.insert(HydrationLog(amountML: 120, loggedAt: date, drinkType: "coffee", coefficient: 0.8))
            ctx.insert(HydrationLog(amountML: 330, loggedAt: date))
            ctx.insert(HydrationLog(amountML: 237, loggedAt: date, source: "healthkit", healthKitUUID: UUID()))
        }
        let s = store(ctx)
        #expect(s.boissonsHabituelles(eauSeule: true) == [.init(boisson: .water, ml: 330)])
        #expect(s.boissonsHabituelles(eauSeule: false) == [.init(boisson: .water, ml: 330), .init(boisson: .coffee, ml: 120)])
    }

    @Test func pointDuJourPourSiri() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        s.profilCourant().sexe = nil
        #expect(s.pointDuJour() == nil)
        s.profilCourant().sexe = .homme
        #expect(s.pointDuJour()?.objectifML == 2000)               // sans attendre Santé ni la météo
        await s.log(ml: 2000)
        #expect(s.pointDuJour() == PointDuJour(consomméML: 2000, objectifML: 2000, prochaine: nil, pourMaintenant: false))
    }

    @Test func raccourcisDeLIcône() {
        let éléments = RaccourcisIcône.éléments(montants: [500, 250, 500])
        #expect(éléments.compactMap(RaccourcisIcône.montant) == [500, 250])
        #expect(RaccourcisIcône.montant(UIApplicationShortcutItem(type: "autre", localizedTitle: "")) == nil)
    }

    // MARK: Urines

    private func recueil(_ fin: Date = .now) -> RecueilUrine {
        RecueilUrine(début: fin.addingTimeInterval(-86_400), fin: fin, passages: [.init(date: fin, ml: 1800)],
                     bu: 2900, objectif: 3000, apport: 1000)
    }

    @Test func recueilSurvitAuRedémarrage() {
        let d = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let u = UrineStore(défauts: d)
        let hier = Date.now.addingTimeInterval(-86_400)
        u.noter(ml: 300)                                        // hors recueil : ignoré
        u.commencer(à: hier)
        u.noter(ml: 300)
        u.noter(ml: 200, à: hier.addingTimeInterval(3600))
        u.cibleML = 2800
        #expect(UrineStore(défauts: d).enCours?.passages.map(\.ml) == [200, 300])
        #expect(UrineStore(défauts: d).cibleML == 2800)
        u.terminer(recueil())
        #expect(UrineStore(défauts: d).enCours == nil)
        #expect(UrineStore(défauts: d).recueils == u.recueils && u.recueils.count == 1)
    }

    @Test func terminerUnRecueil() async throws {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        s.profilCourant().renalLithiase = true
        let hier = Date.now.addingTimeInterval(-86_400)
        s.urine.commencer(à: hier)
        s.urine.noter(ml: 900, à: hier.addingTimeInterval(36_000))
        #expect(s.terminerRecueil() == .tropCourt)
        #expect(s.urine.enCours != nil)
        s.urine.noter(ml: 900)
        ctx.insert(HydrationLog(amountML: 700, loggedAt: hier.addingTimeInterval(7200)))
        ctx.insert(HydrationLog(amountML: 500, loggedAt: hier.addingTimeInterval(-7200)))
        #expect(s.terminerRecueil() == nil)
        let r = try #require(s.urine.recueils.first)
        #expect(r.totalML == 1800 && r.bu == 700 && r.apport == 1000)
        #expect(s.urine.enCours == nil)
    }

    @Test func effacementEtRestaurationDesRecueils() async throws {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        s.urine.terminer(recueil())
        s.urine.cibleML = 2700
        let fichier = try SauvegardeService.contenu(de: ctx, coefficients: [:], urine: s.urine).encoder()
        await s.effacerHistorique(dansSantéAussi: false)
        #expect(s.urine.recueils.isEmpty && s.urine.cibleML == 2700)
        s.urine.cibleML = 2500
        let sauvegarde = try Sauvegarde.décoder(fichier)
        _ = try await s.restaurer(sauvegarde)
        _ = try await s.restaurer(sauvegarde)
        #expect(s.urine.recueils.count == 1 && s.urine.cibleML == 2700)
        await s.effacerToutesLesDonnées(dansSantéAussi: false)
        #expect(s.urine.cibleML == RecueilUrine.cibleParDéfaut)
    }

    @Test func rapportPDF() throws {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        for i in 0..<60 { s.urine.terminer(recueil(.now.addingTimeInterval(Double(-i) * 90_000))) }
        let pdf = RapportPDF.données(try s.rapportRénal(jours: 90), cibleML: 2500, apportML: 1000)
        let document = try #require(CGPDFDocument(CGDataProvider(data: pdf as CFData)!))
        #expect(document.numberOfPages > 1)                     // la liste continue sur les pages suivantes
    }

    // MARK: Transpiration

    private func mesure(_ date: Date = .now) -> MesureTranspiration {
        MesureTranspiration(date: date, minutes: 60, avantKg: 70, aprèsKg: 69.2, buML: 0, urineML: 0, ressentiC: 20)
    }

    @Test func testDeTranspirationSurvitAuRedémarrage() {
        let d = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let t = TranspirationStore(défauts: d)
        t.commencer(poidsKg: 70.4)
        #expect(TranspirationStore(défauts: d).enCours?.poidsKg == 70.4)
        t.terminer(mesure())
        let relu = TranspirationStore(défauts: d)
        #expect(relu.enCours == nil)
        #expect(relu.mesures == t.mesures && relu.mesures.count == 1)
    }

    @Test func peséesIllisiblesMisesDeCôté() {
        let d = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let abîmées = Data("[{]".utf8)
        d.set(abîmées, forKey: "wello.transpiration.mesures")
        let t = TranspirationStore(défauts: d)
        t.terminer(mesure())
        #expect(d.data(forKey: "wello.transpiration.illisibles") == abîmées)
        #expect(TranspirationStore(défauts: d).mesures.count == 1)
    }

    @Test func effacementEtRestaurationDesTests() async throws {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        s.transpiration.terminer(mesure())
        #expect(s.poidsConnu == 69.2)
        let fichier = try SauvegardeService.contenu(de: ctx, coefficients: [:],
                                                    transpiration: s.transpiration.mesures).encoder()
        await s.effacerHistorique(dansSantéAussi: false)
        #expect(s.transpiration.mesures.isEmpty)
        let sauvegarde = try Sauvegarde.décoder(fichier)
        _ = try await s.restaurer(sauvegarde)
        _ = try await s.restaurer(sauvegarde)
        #expect(s.transpiration.mesures.count == 1)
    }

    /// Un fichier démesuré ne remplit pas les préférences ni n'évince les tests présents ; un nouveau test
    /// s'enregistre toujours.
    @Test func testsRestaurésPlafonnés() {
        let t = TranspirationStore(défauts: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!)
        let présent = MesureTranspiration(date: .distantPast, minutes: 60, avantKg: 70, aprèsKg: 69,
                                          buML: 0, urineML: 0, ressentiC: nil)
        t.terminer(présent)
        t.fusionner((0..<1500).map {
            MesureTranspiration(date: Date(timeIntervalSince1970: Double($0)), minutes: 60, avantKg: 70, aprèsKg: 69,
                                buML: 0, urineML: 0, ressentiC: nil)
        })
        #expect(t.mesures.count == TranspirationStore.maxRestaurées)
        #expect(t.mesures.contains(présent))
        #expect(t.mesures.first?.date == Date(timeIntervalSince1970: 1499))
        let nouveau = MesureTranspiration(date: .now, minutes: 60, avantKg: 70, aprèsKg: 69,
                                          buML: 0, urineML: 0, ressentiC: nil)
        t.terminer(nouveau)
        #expect(t.mesures.first == nouveau)
    }

    /// Même séance chaque jour depuis 4 semaines : la prochaine est trouvée, avec sa durée.
    @Test func prochaineSéanceDepuisLesHabitudes() async throws {
        var hk = MockHealthKitService()
        hk.énergieKcal = 300                                   // sport déjà fait aujourd'hui → demain
        let cal = Calendar.current
        let midi = cal.startOfDay(for: .now).addingTimeInterval(43_200)
        hk.séances = (1...28).map {
            SéancePassée(début: cal.date(byAdding: .day, value: -$0, to: midi)!, kcal: 400, minutes: 50)
        }
        let s = store(contexteVierge(), healthKit: hk)
        s.profilCourant().sexe = .homme
        await s.refreshToday(force: true)
        let séance = try #require(s.prochaineSéance)
        #expect(cal.isDateInTomorrow(séance.date))
        #expect(séance.minutes == 45)
        #expect(séance.ressentiC == 34)                         // prévision de demain
    }

    @Test func buDepuisLaPesée() async {
        let s = storeBaseSeule(contexteVierge(), sexe: .homme)
        let pesée = Date.now
        await s.log(ml: 500, date: pesée.addingTimeInterval(-600))
        await s.log(ml: 200, drink: .coffee, coefficient: 0.8)
        #expect(s.buDepuis(pesée) == 200)                       // volume réel, sans coefficient
    }

    // MARK: Persistance immédiate

    /// Réveillée en arrière-plan, l'app peut être suspendue juste après : ce qui n'est pas déjà
    /// sauvegardé est perdu, et les widgets relisent l'ancien total.
    @Test func unePriseEstSauvegardéeAussitôt() async {
        let ctx = contexteVierge()
        let hk = HKEspion()
        let s = store(ctx, healthKit: hk)
        s.profilCourant().sexe = .homme
        await s.log(ml: 250)
        await s.enregistrerPriseDistante(PriseWatch(amountML: 500))
        #expect(!ctx.hasChanges)
        let relues = logs(ModelContext(ctx.container))
        #expect(relues.map(\.amountML).sorted() == [250, 500])
        #expect(relues.allSatisfy { $0.healthSampleUUID != nil })     // sinon réécrites en double
    }

    @Test func effacerVideAussiCeQuiNÉtaitPasSauvegardé() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        await s.refreshToday(force: true)
        ctx.insert(HydrationLog(amountML: 700))                      // pas encore sauvegardée
        await s.effacerHistorique(dansSantéAussi: false)
        #expect(logs(ctx).isEmpty)
        #expect(logs(ModelContext(ctx.container)).isEmpty)
        #expect(s.consomméAujourdhui == 0)
    }

    /// Un échantillon commencé la veille et fini aujourd'hui est rendu à chaque lecture du jour.
    @Test func importÀChevalSurMinuitUneSeuleFois() async {
        let ctx = contexteVierge()
        let hier = jourPassé(ctx)
        let minuit = Calendar.current.startOfDay(for: .now)
        let hk = HKExternes(externes: [PriseEauExterne(id: UUID(), ml: 300, date: minuit.addingTimeInterval(-60))])
        let s = store(ctx, healthKit: hk)
        s.profilCourant().sexe = .homme
        await s.refreshToday(force: true)
        await s.refreshToday(force: true)
        #expect(logs(ctx).count == 1)
        #expect(goal(ctx, hier)?.consumedML == 300)
        #expect(s.consomméAujourdhui == 0)
    }

    /// Relancée en arrière-plan, l'app n'a ni GPS ni prévision : elle ne doit pas effacer les
    /// annonces de chaleur programmées la veille.
    @Test func réveilEnArrièrePlanGardeLesBriefings() async {
        let ctx = contexteVierge()
        let d = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let premier = store(ctx, healthKit: HKEspion(), défauts: d, adaptatif: true)
        premier.profilCourant().sexe = .homme
        await premier.refreshToday(force: true)

        let notifs = NotifsEspion()
        let relancé = store(ctx, healthKit: HKEspion(), notifications: notifs, défauts: d, adaptatif: true)
        await relancé.refreshToday(force: true, enArrièrePlan: true)
        #expect(notifs.briefings.filter { !Calendar.current.isDateInToday($0.date) }.count == 2)
    }

    /// Minuit d'un autre fuseau : l'export doit donner le même total que l'historique.
    @Test func exportLitLeConsomméDuJour() throws {
        let jour = Calendar.current.startOfDay(for: .now).addingTimeInterval(-6 * 3600)
        let goal = DailyGoal(date: jour, baseML: 2000, activityBonusML: 0, weatherBonusML: 0,
                             totalML: 2000, consumedML: 1800)
        let url = try HydrationExporter.summaryFile(goals: [goal])
        defer { HydrationExporter.nettoyer() }
        #expect(try String(contentsOf: url, encoding: .utf8).contains(",1800,2000,"))
    }

    // MARK: Droit Wello+

    private func entitlements(_ transactions: [ValiditéDroit.Transaction]) async -> EntitlementStatus {
        UserDefaults.standard.set("plus", forKey: "wello.premium.status")
        defer { UserDefaults.standard.removeObject(forKey: "wello.premium.status") }
        let e = EntitlementStore(store: MockStoreService(statut: .free, transactions: transactions))
        await e.réévaluer()
        return e.status
    }

    @Test func abonnementExpiréVerrouille() async {
        let ilYA5Jours = Date.now.addingTimeInterval(-5.0 * 86_400.0)
        let expiré = await entitlements([ValiditéDroit.Transaction(expiration: ilYA5Jours, révocation: nil)])
        #expect(expiré == .free)
        let scanVide = await entitlements([])
        #expect(scanVide == .plus)                                   // on ne verrouille pas
    }

    /// Restaurer ses achats hors ligne ne doit pas verrouiller un client qui paie.
    @Test func restaurerHorsLigneNeVerrouillePas() async {
        UserDefaults.standard.set("plus", forKey: "wello.premium.status")
        defer { UserDefaults.standard.removeObject(forKey: "wello.premium.status") }
        let e = EntitlementStore(store: MockStoreService(statut: .free, transactions: []))
        await e.restaurer()
        #expect(e.status == .plus)
    }

    // MARK: Démarrage avant déverrouillage

    /// Comme `WelloShared` dans l'app : la base vit aussi longtemps que le process.
    private static var basesGardées: [ModelContainer] = []

    /// Base illisible au lancement, puis ouverte : l'app doit la retrouver, avec ce qui a été saisi
    /// entre-temps, sans attendre d'être relancée.
    @Test func baseOuverteAprèsLeLancement() throws {
        let vraie = contexteVierge().container
        vraie.mainContext.insert(UserProfile())
        try vraie.mainContext.fetch(FetchDescriptor<UserProfile>()).first?.sexe = .femme
        vraie.mainContext.insert(HydrationLog(amountML: 400))
        try vraie.mainContext.save()

        // `Assemblage` branche des rappels (montre, widget) qui survivent au test : une base libérée
        // entre-temps ferait planter SwiftData, et toute la suite avec.
        Self.basesGardées.append(vraie)

        var déverrouillé = false
        let a = Assemblage(ouvrirBase: { déverrouillé ? vraie : nil })
        let repli = a.services.store
        #expect(!a.persistant && repli.consomméAujourdhui == 0)
        repli.profilCourant().sexe = .homme
        a.services.container.mainContext.insert(HydrationLog(amountML: 250))
        a.rouvrirSiNécessaire()
        #expect(a.services.store === repli)                          // toujours verrouillé : rien ne bouge

        déverrouillé = true
        a.rouvrirSiNécessaire()
        #expect(a.persistant && a.services.container === vraie)
        #expect(a.services.store.consomméAujourdhui == 650)
        #expect(a.services.store.profilCourant().sexe == .femme)     // le vrai profil l'emporte
        #expect(logs(ModelContext(vraie)).count == 2)

        let remonté = a.services.store
        a.rouvrirSiNécessaire()
        #expect(a.services.store === remonté)
    }

    // MARK: Base partagée

    @Test func seuleUneCorruptionProuvéeÉcarteLaBase() throws {
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dossier) }
        let saine = dossier.appendingPathComponent("saine.store")
        let c = try ModelContainer(for: UserProfile.self, DailyGoal.self, HydrationLog.self,
                                   configurations: ModelConfiguration(url: saine))
        let ctx = ModelContext(c); ctx.insert(HydrationLog(amountML: 250)); try ctx.save()
        #expect(!WelloShared.estCorrompu(saine))
        #expect(!WelloShared.estCorrompu(dossier.appendingPathComponent("absente.store")))
        let abîmée = dossier.appendingPathComponent("abimee.store")
        try Data(repeating: 0x41, count: 8192).write(to: abîmée)
        #expect(WelloShared.estCorrompu(abîmée))
    }

    /// L'effacement vise les anciennes copies de la base, jamais la base courante ni un autre fichier.
    @Test func copiesAnciennesSansLaBaseCourante() throws {
        let fm = FileManager.default
        let dossier = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dossier, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dossier) }
        let courants = ["Wello.store", "Wello.store-wal", "Wello.store-shm", "autre.corrompu-1"]
        let anciens = ["default.store", "default.store-wal", "Wello.store.corrompu-17", "Wello.store-wal.corrompu-17"]
        for nom in courants + anciens { try Data([1]).write(to: dossier.appendingPathComponent(nom)) }
        let copies = WelloShared.copiesAnciennes(localURL: dossier.appendingPathComponent("default.store"),
                                                 partagéURL: dossier.appendingPathComponent("Wello.store"))
        #expect(Set(copies.map(\.lastPathComponent)) == Set(anciens))
    }

    /// Un partage interrompu ne laisse pas de fichier de santé en clair.
    @Test func nettoyageDesExports() throws {
        let fm = FileManager.default
        let export = fm.temporaryDirectory.appendingPathComponent("Wello-sauvegarde-test.json")
        let autre = fm.temporaryDirectory.appendingPathComponent("autre-\(UUID().uuidString).json")
        defer { try? fm.removeItem(at: autre) }
        for url in [export, autre] { try Data([1]).write(to: url) }
        HydrationExporter.nettoyer()
        #expect(!fm.fileExists(atPath: export.path))
        #expect(fm.fileExists(atPath: autre.path))
    }

    // MARK: Série et Watch

    @Test func unJourSansDonnéeInterromptLaSérie() async {
        let ctx = contexteVierge()
        let cal = Calendar.current
        let jour = cal.startOfDay(for: .now)
        for d in [1, 2, 9, 10] {
            ctx.insert(DailyGoal(date: cal.date(byAdding: .day, value: -d, to: jour)!, baseML: 2000,
                                 activityBonusML: 0, weatherBonusML: 0, totalML: 2000, consumedML: 2000))
        }
        // Le store backfille `consumedML` depuis les prises au 1ᵉʳ lancement : on lui en donne.
        for d in [1, 2, 9, 10] {
            ctx.insert(HydrationLog(amountML: 2000, loggedAt: cal.date(byAdding: .day, value: -d, to: jour)!))
        }
        let s = storeBaseSeule(ctx, sexe: .homme)
        await s.refreshToday(force: true)
        #expect(s.sérieCourante == 2)
    }

    private final class WatchEspion: WatchSyncing, @unchecked Sendable {
        var poussés: [WatchSyncSnapshot] = []
        var accepte = true
        func pousser(_ snapshot: WatchSyncSnapshot) -> Bool { poussés.append(snapshot); return accepte }
    }

    /// Un recalcul sans rien de neuf ne réveille pas la montre ; un envoi refusé est retenté.
    @Test func laMontreNEstPousséeQueSiÇaChange() async {
        let ctx = contexteVierge()
        let montre = WatchEspion()
        var hk = MockHealthKitService(); hk.énergieKcal = 0
        var w = MockWeatherService(); w.snapshot = nil
        let s = store(ctx, healthKit: hk, weather: w, watchSync: montre)
        s.profilCourant().sexe = .homme
        await s.refreshToday(force: true)
        let aprèsPremier = montre.poussés.count
        #expect(aprèsPremier > 0)
        await s.refreshToday(force: true)
        #expect(montre.poussés.count == aprèsPremier)

        await s.log(ml: 250)
        #expect(montre.poussés.count == aprèsPremier + 1)
        #expect(montre.poussés.last?.consomméML == 250)

        montre.accepte = false
        await s.log(ml: 250)
        let refusé = montre.poussés.count
        montre.accepte = true
        await s.refreshToday(force: true)
        #expect(montre.poussés.count == refusé + 1)
    }

    /// Série plus longue que la première tranche lue, puis coupée au-delà.
    @Test(arguments: [29, 30, 31, 130])
    func sérieLueParTranches(jours: Int) async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)   // avant les objectifs : le backfill les remettrait à 0
        let cal = Calendar.current
        let aujourdhui = cal.startOfDay(for: .now)
        for j in 1...(jours + 5) {
            ctx.insert(DailyGoal(date: cal.date(byAdding: .day, value: -j, to: aujourdhui)!, baseML: 2000,
                                 activityBonusML: 0, weatherBonusML: 0, totalML: 2000,
                                 consumedML: j == jours + 1 ? 0 : 2000))
        }
        await s.log(ml: 100)
        #expect(s.sérieCourante == jours)
    }

    /// Supprimée ou effacée sur l'iPhone, une prise que la montre renvoie ne revient pas, et la montre
    /// apprend qu'elle doit l'oublier.
    @Test func priseSuppriméeRenvoyéeParLaMontre() async {
        let ctx = contexteVierge()
        let montre = WatchEspion()
        let s = store(ctx, watchSync: montre)
        s.profilCourant().sexe = .homme
        let supprimée = PriseWatch(amountML: 250), effacée = PriseWatch(amountML: 500)
        await s.enregistrerPriseDistante(supprimée)
        await s.annulerDernièrePrise()
        await s.enregistrerPriseDistante(effacée)
        await s.effacerHistorique(dansSantéAussi: false)
        for prise in [supprimée, effacée] {
            montre.poussés = []
            await s.enregistrerPriseDistante(prise)
            #expect(montre.poussés.last?.supprimées.contains(prise.id) == true)
            #expect(montre.poussés.last?.acquittés.contains(prise.id) == false)
        }
        #expect(logs(ctx).isEmpty)
    }

    @Test func annulationAuPoignetDansLesDeuxOrdres() async {
        let ctx = contexteVierge()
        let s = storeBaseSeule(ctx, sexe: .homme)
        let reçue = PriseWatch(amountML: 250), enRetard = PriseWatch(amountML: 500)
        await s.enregistrerPriseDistante(reçue)
        await s.annulerPriseDistante(AnnulationWatch(id: reçue.id))
        await s.enregistrerPriseDistante(reçue)                      // 2ᵉ canal, livré après coup
        await s.annulerPriseDistante(AnnulationWatch(id: enRetard.id))
        await s.enregistrerPriseDistante(enRetard)                   // annulée avant d'arriver
        #expect(logs(ctx).isEmpty)
        #expect(s.consomméAujourdhui == 0)
    }
}
