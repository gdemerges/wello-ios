import Foundation
import SwiftData
import WelloKit
import WidgetKit
import OSLog

/// Signaux « effectifs » des services, pour le diagnostic affiché au Profil :
/// non pas le statut d'autorisation brut (HealthKit masque le statut de lecture),
/// mais ce qui a réellement fonctionné au dernier rafraîchissement.
struct ÉtatServices: Sendable {
    var localisationDisponible = false
    var météoDisponible = false
    var notificationsAutorisées = false

    /// Tout fonctionne : on masque alors le diagnostic.
    var tousOK: Bool { météoDisponible && notificationsAutorisées }
}

/// Mode courant des rappels, pour le sous-titre du Profil.
enum ModeRappels: Sendable, Equatable { case fixe, apprentissage, adaptatif }

/// État des rappels exposé à l'UI (mode + fenêtre détectée si adaptatif).
struct ÉtatRappels: Sendable, Equatable {
    var mode: ModeRappels = .fixe
    var fenêtre: FenêtreÉveil?
}

/// Prochaine séance habituelle (aujourd'hui ou dans les 3 jours), pour le plan de boisson.
struct SéanceÀVenir: Sendable, Equatable {
    let date: Date
    let minutes: Int
    let ressentiC: Double?
}

/// Réponse à « où j'en suis ? ».
struct PointDuJour: Sendable, Equatable {
    let consomméML: Int
    let objectifML: Int
    /// Prochain verre conseillé ; `nil` si l'objectif est atteint ou la journée finie.
    let prochaine: PriseConseillée?
    let pourMaintenant: Bool
}

/// Fraîcheur des données qui alimentent l'objectif et le consommé.
struct ÉtatSourcesHydratation: Sendable, Equatable {
    var objectifCalculéÀ: Date?
    var énergieLueÀ: Date?
    var météoCapturéeÀ: Date?
    var importsSantéLusÀ: Date?
    var importsSantéAjoutés: Int = 0
}

/// Orchestrateur central : calcule/rafraîchit l'objectif du jour et enregistre les prises d'eau.
/// Injecté dans l'environnement SwiftUI. Source de vérité du « consommé » = somme des HydrationLog.
@MainActor
@Observable
final class HydrationStore {
    private let modelContext: ModelContext
    private let healthKit: HealthKitServicing
    private let weather: WeatherServicing
    private let location: LocationServicing
    private let notifications: NotificationServicing
    private let watchSync: WatchSyncing
    private let calculator = HydrationCalculator()
    private let planner = AdaptiveReminderPlanner()
    /// Live Activity de progression du jour (écran verrouillé + Dynamic Island). Inerte si désactivée.
    private let liveActivity: LiveActivityManager
    /// Lit le palier au moment de planifier (injecté pour découpler le store de l'EntitlementStore).
    private let rappelsAdaptatifsDébloqués: @MainActor () -> Bool
    /// Caches hors SwiftData. Injecté : partagé entre tests, un relevé météo fuyait de l'un à l'autre.
    private let défauts: UserDefaults

    /// Objectif détaillé du jour, recalculé par `refreshToday()`.
    private(set) var breakdown: GoalBreakdown?
    /// Vrai si la météo n'a pas pu être récupérée (réseau/localisation) — distinct d'un bonus à 0.
    private(set) var météoIndisponible = false
    /// État effectif des services, rafraîchi à chaque `refreshToday()`.
    private(set) var étatServices = ÉtatServices()
    /// Mode courant des rappels (lu par le Profil). Mis à jour à chaque replanification.
    private(set) var étatRappels = ÉtatRappels() {
        didSet {
            guard étatRappels.fenêtre != oldValue.fenêtre else { return }
            publierFenêtre()
        }
    }
    /// Réveil et coucher réglés par l'utilisateur. Ils priment sur ceux qu'on déduit du sommeil ou des
    /// habitudes ; `nil` = automatique.
    private(set) var journéeRéglée: FenêtreÉveil?
    /// Journée d'éveil retenue partout : plan du jour, rythme, rappels, briefing, widgets.
    var fenêtre: FenêtreÉveil { journéeRéglée ?? étatRappels.fenêtre ?? .défaut }
    /// Fraîcheur des données affichée dans la carte de confiance de l'accueil.
    private(set) var étatSources = ÉtatSourcesHydratation()
    /// Vrai si l'utilisateur a coupé les rappels pour aujourd'hui (persisté : survit au relaunch
    /// et à tout nouveau log, contrairement à un simple `@State` de vue). Se réinitialise seul
    /// le lendemain (comparaison au jour courant, pas de nettoyage explicite nécessaire).
    private(set) var rappelsCoupésAujourdhui = false
    /// Série d'objectifs atteints en cours (aujourd'hui compris s'il est atteint). Mémoïsée ici
    /// plutôt que recalculée dans le `body` de l'accueil : sinon chaque évaluation rechargeait
    /// **tout** l'historique des prises pour en reconstruire le consommé jour par jour.
    private(set) var sérieCourante = 0
    /// Consommé effectif du jour (ml), mémoïsé. La série, le mirroir Watch et la Live Activity
    /// le lisaient tous les trois : chaque prise enregistrée refaisait donc trois fois le même
    /// fetch des prises du jour. Recalculé une seule fois par mutation, dans `propagerChangement`.
    private(set) var consomméAujourdhui = 0
    /// Cache météo du jour (≤ 30 min) en mémoire ; doublé d'un cache persistant (UserDefaults).
    private var météoCache: (snapshot: WeatherSnapshot, capturéeÀ: Date)?
    /// Prévision J+1…J+3 pour la carte « tendance météo » des Analyses. Récupérée à la demande
    /// (pas à chaque `refreshToday`) : hors du chemin critique du calcul d'objectif, elle ne doit
    /// ni ralentir le démarrage ni déclencher un fix GPS supplémentaire au réveil en arrière-plan.
    private(set) var prévisionMétéo: [PrévisionJour]?
    /// Ce que la journée demande de plus qu'un jour calme (carte de l'accueil). `nil` : rien à dire.
    private(set) var briefing: Briefing?
    private(set) var prochaineSéance: SéanceÀVenir?
    /// Tests de transpiration. Portés par le store : effacement et restauration passent par lui.
    let transpiration: TranspirationStore
    /// Recueils d'urine (mode calculs rénaux), pour les mêmes raisons.
    let urine: UrineStore
    /// Séances des dernières semaines, relues une fois par jour : elles ne servent qu'à repérer
    /// l'heure habituelle du sport.
    private var séancesRécentes: (séances: [SéancePassée], jour: Date)?
    /// Dernière position connue, en mémoire seulement : la prévision la réutilise au lieu de
    /// relancer un relevé GPS juste après celui de la météo du jour.
    private var dernièresCoordonnées: (latitude: Double, longitude: Double)?
    /// Persisté : relancée en arrière-plan (sans GPS), l'app reprogrammait les matins sans prévision et
    /// effaçait les annonces de chaleur.
    private var prévisionCache: (jours: [PrévisionJour], capturéeÀ: Date)? {
        didSet {
            défauts.set(prévisionCache?.capturéeÀ, forKey: Clés.prévisionDate)
            défauts.set(prévisionCache?.jours.map { [$0.date.timeIntervalSince1970, $0.apparentTemperatureC] },
                        forKey: Clés.prévisionJours)
        }
    }
    /// Fenêtre de validité de la prévision : plus large que la météo du jour (les tendances à
    /// 3 jours changent lentement), pour épargner un appel réseau à chaque ouverture des Analyses.
    private static let fenêtrePrévision: TimeInterval = 3 * 3600
    /// Recalcul différé demandé par le Profil (un cran de stepper = un `refreshToday` complet
    /// sinon). Conservé pour annuler le précédent à chaque nouveau cran.
    private var tâcheRecalcul: Task<Void, Never>?
    private var tâcheJournée: Task<Void, Never>?
    /// Dernier recalcul réussi : sert à throttler les rafraîchissements redondants.
    private var dernierRefresh: Date?
    /// Jour (minuit) auquel se rapporte `breakdown` : app restée ouverte, celui d'hier est périmé.
    private var jourObjectif: Date?
    /// Énergie du dernier calcul d'objectif du jour : évite un recalcul quand Santé nous réveille
    /// sans rien de neuf (chaque observateur se déclenche une fois à son enregistrement).
    private var dernièreÉnergie: Double?
    private var refreshEnCours = 0
    private var observationDémarrée = false
    private var synchroSantéEnCours = false
    /// Dernière prise saisie avec une heure passée, et l'instant réel de sa saisie : « Annuler »
    /// doit viser ce qu'on vient d'ajouter, pas la prise à l'heure la plus tardive.
    private var rattrapage: (prise: HydrationLog, saisieÀ: Date)?
    /// Ce que widgets et montre affichent déjà : inutile de les réveiller pour leur redonner la même chose.
    private var widgetsPubliés: ContenuWidgets?
    private var montrePubliée: WatchSyncSnapshot?
    /// Sommeil relu à chaque recalcul, pas à chaque verre : deux semaines d'échantillons Santé.
    private var sommeilLu: (périodes: [PériodeSommeil], à: Date)?
    /// L'autorisation HealthKit n'est demandée qu'une fois par session.
    private var autorisationDemandée = false

    /// Matins programmés d'avance. La prévision météo n'en couvre pas davantage.
    nonisolated static let joursBriefing = 3
    nonisolated static let cléOnboardingFait = "wello.hasOnboarded"
    /// Ancienneté maximale d'une prise du widget encore à écrire dans Santé (écriture refusée ou
    /// appareil verrouillé : on réessaie à chaque réveil, pas indéfiniment).
    private static let retardSantéMax: TimeInterval = 7 * 86400

    private enum Clés {
        static let météoRessentie = "wello.meteo.ressentieC"
        static let météoAltitude = "wello.meteo.altitudeM"
        static let météoDate = "wello.meteo.capturéeA"
        /// Prévision J+1…J+3 : date du relevé, puis couples [epoch du jour, ressenti °C].
        static let prévisionDate = "wello.prevision.capturéeA"
        static let prévisionJours = "wello.prevision.jours"
        /// UUIDs d'imports externes supprimés (→ epoch), pour ne pas les réimporter le jour même.
        static let pierresTombales = "wello.import.pierresTombales"
        /// UUIDs de prises Watch supprimées (→ epoch), au cas où la montre les renverrait.
        static let prisesWatchSupprimées = "wello.watch.prisesSupprimées"
        /// Date du jour où l'utilisateur a coupé les rappels via le bouton cloche de l'accueil.
        static let rappelsCoupésDate = "wello.rappels.coupesDate"
        /// Fin de la dernière séance déjà notifiée (dédup du rappel post-séance).
        static let dernierPostSéance = "wello.dernierPostSéance"
        /// Briefing du matin refusé par l'utilisateur (absent = accepté).
        static let briefingCoupé = "wello.briefing.coupe"
        /// Réveil et coucher réglés à la main (minutes depuis minuit ; absent = automatique).
        static let journée = "wello.journee"
        /// Onboarding terminé (posé par `RootView` via `@AppStorage`).
        static let onboardingFait = HydrationStore.cléOnboardingFait
        /// Backfill de `DailyGoal.consumedML` effectué (colonne ajoutée après coup).
        static let consomméDénormalisé = "wello.migration.consumedML"

        /// Les caches de suivi écrits hors SwiftData — hors achats et préférences d'affichage,
        /// qui ne sont pas des données de suivi. Effacés par les deux gestes du Profil
        /// (`onboardingFait` ne l'est que par la remise à zéro complète).
        static let donnéesDeSuivi = [météoRessentie, météoAltitude, météoDate, prévisionDate, prévisionJours,
                                     pierresTombales, rappelsCoupésDate, dernierPostSéance]
    }

    /// Durée de vie d'une pierre tombale : au-delà, l'échantillon est hors de la fenêtre d'import
    /// journalière (`depuis: début`), donc plus aucun risque de réimport.
    private static let ttlPierreTombale: TimeInterval = 2 * 86400

    private var pierresTombalesBrutes: [String: Double] {
        (défauts.dictionary(forKey: Clés.pierresTombales) as? [String: Double]) ?? [:]
    }

    /// UUIDs d'imports externes récemment supprimés (purge/lecture pure, testée dans WelloKit).
    private var pierresTombales: Set<UUID> {
        PierresTombales.valides(pierresTombalesBrutes, maintenant: .now, ttl: Self.ttlPierreTombale)
    }

    /// Marque un UUID d'import externe comme supprimé (avec purge des entrées expirées).
    private func ajouterPierreTombale(_ uuid: UUID) {
        let màj = PierresTombales.enAjoutant(uuid, à: pierresTombalesBrutes,
                                             maintenant: .now, ttl: Self.ttlPierreTombale)
        défauts.set(màj, forKey: Clés.pierresTombales)
    }

    /// Fenêtre de throttle du recalcul et de validité du cache météo.
    private static let fenêtreRefresh: TimeInterval = 600    // 10 min
    private static let fenêtreMétéo: TimeInterval = 1800     // 30 min
    private static let fenêtreSommeil: TimeInterval = 3600   // 1 h
    /// Délai de coalescence des réglages du Profil : le temps qu'un utilisateur qui maintient un
    /// stepper s'arrête, sans que l'objectif affiché paraisse en retard.
    private static let délaiRecalcul: Duration = .milliseconds(500)
    /// Horizon de calcul de la série (jours) : borne le fetch, une série plus longue relèverait
    /// de la fiction.
    private static let joursSérie = 400

    init(modelContext: ModelContext,
         healthKit: HealthKitServicing,
         weather: WeatherServicing,
         location: LocationServicing,
         notifications: NotificationServicing,
         watchSync: WatchSyncing = MockWatchSync(),
         défauts: UserDefaults = .standard,
         rappelsAdaptatifsDébloqués: @escaping @MainActor () -> Bool = { false }) {
        self.modelContext = modelContext
        self.healthKit = healthKit
        self.weather = weather
        self.location = location
        self.notifications = notifications
        self.watchSync = watchSync
        self.rappelsAdaptatifsDébloqués = rappelsAdaptatifsDébloqués
        self.défauts = défauts
        self.liveActivity = LiveActivityManager(défauts: défauts)
        self.transpiration = TranspirationStore(défauts: défauts)
        self.urine = UrineStore(défauts: défauts)
        self.rappelsCoupésAujourdhui = Self.rappelsCoupésEncoreValide(défauts)
        self.journéeRéglée = FenêtreÉveil.réglée(défauts.array(forKey: Clés.journée) as? [Int])
        if let capturée = défauts.object(forKey: Clés.prévisionDate) as? Date,
           let jours = défauts.array(forKey: Clés.prévisionJours) as? [[Double]] {
            self.prévisionCache = (jours.filter { $0.count == 2 }.map {
                PrévisionJour(date: Date(timeIntervalSince1970: $0[0]), apparentTemperatureC: $0[1])
            }, capturée)
        }
        backfillConsomméSiNécessaire()
        self.consomméAujourdhui = consommé(du: .now)
    }

    /// Renseigne `DailyGoal.consumedML` sur les objectifs déjà en base — la colonne a été ajoutée
    /// après coup, les jours existants la portent à 0. Un seul passage complet sur l'historique,
    /// une fois pour toutes (ensuite `propagerChangement` maintient la colonne à jour).
    private func backfillConsomméSiNécessaire() {
        let defaults = défauts
        guard !defaults.bool(forKey: Clés.consomméDénormalisé) else { return }
        let cal = Calendar.current
        var parJour: [Date: Int] = [:]
        for log in (try? modelContext.fetch(FetchDescriptor<HydrationLog>())) ?? [] {
            parJour[cal.startOfDay(for: log.loggedAt), default: 0] += log.effectiveML
        }
        for goal in (try? modelContext.fetch(FetchDescriptor<DailyGoal>())) ?? [] {
            goal.consumedML = clampedDayTotal(parJour[cal.startOfDay(for: goal.date)] ?? 0)
        }
        defaults.set(true, forKey: Clés.consomméDénormalisé)
    }

    /// Vrai si une coupure « pour aujourd'hui » a été posée ce jour même (sinon périmée : un
    /// nouveau jour réactive tacitement les rappels sans action explicite de l'utilisateur).
    private static func rappelsCoupésEncoreValide(_ défauts: UserDefaults) -> Bool {
        guard let date = défauts.object(forKey: Clés.rappelsCoupésDate) as? Date else { return false }
        return Calendar.current.isDateInToday(date)
    }

    /// Récupère ou crée l'unique profil utilisateur.
    func profilCourant() -> UserProfile {
        let descripteur = FetchDescriptor<UserProfile>()
        if let existant = try? modelContext.fetch(descripteur).first {
            return existant
        }
        let nouveau = UserProfile()
        modelContext.insert(nouveau)
        return nouveau
    }

    /// Recalcul demandé par un réglage du Profil (steppers, pickers, toggles). Coalescé : chaque
    /// nouveau cran annule le précédent, et un seul `refreshToday` part une fois la main levée —
    /// sans quoi chaque cran déclenchait lecture HealthKit, import des prises Santé et
    /// replanification des notifications.
    func demanderRecalcul() {
        tâcheRecalcul?.cancel()
        tâcheRecalcul = Task { [weak self] in
            try? await Task.sleep(for: Self.délaiRecalcul)
            guard !Task.isCancelled else { return }
            await self?.refreshToday(force: true)
        }
    }

    /// Branche l'observation HealthKit en arrière-plan : une séance terminée le soir relève
    /// l'objectif, replanifie les rappels et rafraîchit widget + Live Activity **sans attendre**
    /// que l'utilisateur rouvre l'app. Idempotent.
    func démarrerObservationSanté() {
        guard !observationDémarrée else { return }
        observationDémarrée = true
        healthKit.observerEnArrièrePlan { [weak self] changement in
            await self?.traiter(changement)
        }
    }

    private func traiter(_ changement: ChangementSanté) async {
        switch changement {
        case .boisson:
            // Se déclenche aussi pour les verres que Wello vient d'écrire : on importe, sans plus.
            guard profilCourant().sexe != nil else { return }
            amorcerJour()
            let ajoutés = await importerEauHealthKit()
            étatSources.importsSantéLusÀ = .now
            guard ajoutés > 0 else { return }
            étatSources.importsSantéAjoutés = ajoutés
            propagerChangement()
            if let objectif = breakdown?.totalML { await planifierSelonPalier(objectifML: objectif) }
        case .séance:
            amorcerJour()
            // Un recalcul en cours n'a pas encore lu l'énergie : il verra cette séance.
            if refreshEnCours > 0, dernièreÉnergie == nil { return }
            guard await healthKit.énergieActiveDuJour() != dernièreÉnergie else { return }
            await refreshToday(force: true, enArrièrePlan: true)
        }
    }

    /// Garantit un objectif **du jour** sans rien attendre : celui déjà en base, sinon un provisoire
    /// (profil + météo déjà relevée, sans activité). Au premier lancement du matin, l'accueil
    /// affichait « / 0 ml » le temps que Santé, le GPS et la météo répondent.
    private func amorcerJour() {
        let jour = Calendar.current.startOfDay(for: .now)
        guard breakdown == nil || jourObjectif != jour else { return }
        dernièreÉnergie = nil
        rappelsCoupésAujourdhui = Self.rappelsCoupésEncoreValide(défauts)
        let profil = profilCourant()
        guard let sexe = profil.sexe else { return }
        if let persisté = objectifDuJourPersisté() {
            breakdown = persisté
        } else {
            let provisoire = calculator.calculate(entrées(profil, sexe: sexe, énergie: 0,
                                                          météo: météoCachéeValide(fenêtre: nil)?.snapshot))
            breakdown = provisoire
            upsertDailyGoal(provisoire)
        }
        jourObjectif = jour
        propagerChangement()
    }

    /// Demande l'accès à Santé, une fois par session.
    private func autoriserSanté() async {
        guard !autorisationDemandée else { return }
        await healthKit.requestAuthorization()
        autorisationDemandée = true
        démarrerObservationSanté()
    }

    /// Enchaîne les demandes système (Santé, position, notifications) depuis la page de l'onboarding
    /// qui les explique. Déjà répondues, elles ne s'affichent plus. Sans cette étape, elles
    /// s'empilaient par-dessus l'offre Wello+ présentée juste après.
    func demanderAutorisations() async {
        await autoriserSanté()
        await location.demanderAutorisation()
        if profilCourant().remindersEnabled { _ = await notifications.requestAuthorization() }
    }

    private func entrées(_ profil: UserProfile, sexe: BiologicalSex, énergie: Double,
                         météo: WeatherSnapshot?) -> CalculatorInputs {
        CalculatorInputs(sex: sexe, activeEnergyKcal: énergie, weather: météo,
                         physiologicalState: profil.etatPhysio,
                         renalBonusML: profil.renalBonusEffectifML,
                         bodyWeightKg: profil.poidsPourCalcul,
                         tuning: profil.tuning)
    }

    /// Recalcule l'objectif du jour à partir du sexe (base EFSA), de l'énergie active et de la
    /// météo (best-effort), puis met à jour (upsert) le DailyGoal du jour. Replanifie les rappels.
    /// Throttlé (10 min, même jour) ; `force` court-circuite. Si le sexe n'est pas renseigné,
    /// aucun objectif n'est calculé (choix forcé à l'onboarding).
    func refreshToday(force: Bool = false, enArrièrePlan: Bool = false) async {
        if !force, let dernier = dernierRefresh,
           Date.now.timeIntervalSince(dernier) < Self.fenêtreRefresh,
           Calendar.current.isDate(dernier, inSameDayAs: .now) {
            // Recalcul throttlé, mais une prise a pu être saisie hors de l'app entre-temps
            // (widget, Siri, Bouton Action) : on resynchronise le consommé — et lui seul — plutôt
            // que de laisser série, Watch et Live Activity sur une valeur périmée.
            if consommé(du: .now) != consomméAujourdhui {
                propagerChangement()
                // Objectif peut-être atteint entre-temps : les rappels du jour n'ont plus lieu d'être.
                if let objectif = breakdown?.totalML { await planifierSelonPalier(objectifML: objectif) }
            }
            await écrirePrisesDuWidgetDansSanté()
            return
        }

        // Réévalue la coupure « pour aujourd'hui » : périmée dès le changement de jour, même si
        // l'app est restée ouverte au passage de minuit sans action explicite de l'utilisateur.
        rappelsCoupésAujourdhui = Self.rappelsCoupésEncoreValide(défauts)

        let profil = profilCourant()
        guard let sexe = profil.sexe else {
            breakdown = nil   // pas d'objectif tant que le sexe n'est pas renseigné
            return
        }
        // Un réveil en arrière-plan (sans météo fraîche) ne doit pas dispenser du vrai recalcul à
        // l'ouverture suivante.
        if !enArrièrePlan { dernierRefresh = .now }
        sommeilLu = nil
        refreshEnCours += 1
        defer { refreshEnCours -= 1 }

        // Affichage immédiat, avant tout `await` ; le calcul ci-dessous l'affine en douceur.
        amorcerJour()

        // Demande d'autorisation HealthKit une seule fois par session (inutile ensuite). Réveillé
        // en arrière-plan, on ne demande rien : aucune interface ne peut s'afficher, et une
        // observation qui se déclenche prouve que la lecture est déjà accordée.
        if !enArrièrePlan { await autoriserSanté() }
        let énergie = await healthKit.énergieActiveDuJour()
        dernièreÉnergie = énergie
        étatSources.énergieLueÀ = .now

        // En arrière-plan, on se contente de la météo en cache : un fix GPS hors premier plan
        // est lent, peu fiable, et ferait patienter le réveil HealthKit (qui doit être acquitté
        // vite). Un bonus météo légèrement daté vaut mieux qu'un réveil qui expire.
        let (snapshot, localisationOK, météoCapturéeÀ) = await météoActuelle(autoriserGPS: !enArrièrePlan)
        // Sans GPS en arrière-plan, l'absence de météo n'est pas une panne à signaler.
        if snapshot != nil || !enArrièrePlan { météoIndisponible = (snapshot == nil) }
        étatSources.météoCapturéeÀ = météoCapturéeÀ

        let resultat = calculator.calculate(entrées(profil, sexe: sexe, énergie: énergie, météo: snapshot))
        breakdown = resultat
        jourObjectif = Calendar.current.startOfDay(for: .now)
        étatSources.objectifCalculéÀ = .now
        upsertDailyGoal(resultat)
        propagerChangement()

        await écrirePrisesDuWidgetDansSanté()
        let importsAjoutés = await importerEauHealthKit()
        étatSources.importsSantéLusÀ = .now
        étatSources.importsSantéAjoutés = importsAjoutés
        // Les prises importées changent le consommé du jour : sans cette seconde propagation,
        // jauge, série, widget et Live Activity restaient sur la valeur d'avant l'import.
        if importsAjoutés > 0 { propagerChangement() }

        let notifsOK = await notifications.autorisationAccordée()
        étatServices = ÉtatServices(localisationDisponible: localisationOK,
                                    météoDisponible: snapshot != nil,
                                    notificationsAutorisées: notifsOK)

        if profil.remindersEnabled {
            _ = await notifications.requestAuthorization()
            await planifierSelonPalier(objectifML: resultat.totalML)
            await détecterPostSéance()
        }
        await préparerBriefings(enArrièrePlan: enArrièrePlan)
    }

    // MARK: Journée d'éveil

    /// Règle le réveil et le coucher (`nil` = automatique), puis replace rappels et briefings.
    func réglerJournée(_ nouvelle: FenêtreÉveil?) {
        enregistrerJournée(nouvelle)
        tâcheJournée?.cancel()
        tâcheJournée = Task { [weak self] in
            // Une molette d'horloge émet une valeur par cran.
            try? await Task.sleep(for: Self.délaiRecalcul)
            guard !Task.isCancelled, let self else { return }
            if let objectif = breakdown?.totalML { await planifierSelonPalier(objectifML: objectif) }
            await programmerBriefings()
        }
    }

    private func enregistrerJournée(_ nouvelle: FenêtreÉveil?) {
        guard nouvelle != journéeRéglée else { return }
        journéeRéglée = nouvelle
        défauts.set(nouvelle?.minutes, forKey: Clés.journée)
        // Rappels coupés, rien ne la recalculerait : elle garderait l'ancien réglage.
        if nouvelle == nil { étatRappels.fenêtre = nil }
        publierFenêtre()
    }

    /// Recopie la journée d'éveil pour les widgets.
    private func publierFenêtre() {
        // Pas depuis un test ou une preview, qui ont leurs propres préférences.
        guard défauts === UserDefaults.standard, WelloShared.fenêtre != fenêtre else { return }
        WelloShared.fenêtre = fenêtre
        rechargerWidgets()
    }

    // MARK: Boissons habituelles

    /// Boissons souvent prises, les plus probables à cette heure-ci. Les prises importées de Santé
    /// n'en font pas partie : elles se saisissent ailleurs.
    func boissonsHabituelles(eauSeule: Bool) -> [BoissonHabituelle] {
        guard let début = Calendar.current.date(byAdding: .day, value: -BoissonsHabituelles.jours, to: .now) else { return [] }
        let descripteur = FetchDescriptor<HydrationLog>(
            predicate: #Predicate { $0.loggedAt >= début && $0.source != "healthkit" })
        let prises = ((try? modelContext.fetch(descripteur)) ?? []).map { ($0.drink, $0.amountML, $0.loggedAt) }
        return BoissonsHabituelles.repérer(prises, montantsEau: profilCourant().quickAdds,
                                           eauSeule: eauSeule, maintenant: .now)
    }

    // MARK: État du jour (Siri)

    /// Où en est la journée, ou `nil` tant que le profil n'est pas renseigné.
    func pointDuJour() -> PointDuJour? {
        amorcerJour()
        guard profilCourant().sexe != nil, let objectif = breakdown?.totalML else { return nil }
        let début = Calendar.current.startOfDay(for: .now)
        let duJour = FetchDescriptor<HydrationLog>(predicate: #Predicate { $0.loggedAt >= début })
        let dernière = ((try? modelContext.fetch(duJour)) ?? []).map(\.loggedAt).max()
        let plan = PlanDuJour(objectifML: objectif, consomméML: consomméAujourdhui, maintenant: .now,
                              fenêtre: fenêtre, verreML: profilCourant().quickAdd2, dernièrePrise: dernière)
        return PointDuJour(consomméML: consomméAujourdhui, objectifML: objectif, prochaine: plan.prochaine,
                            pourMaintenant: plan.estPourMaintenant(.now))
    }

    // MARK: Briefing du matin

    /// Notification du matin (Wello+). Le réglage vit hors du profil : c'est une préférence de
    /// l'appareil, pas une donnée de calcul.
    var briefingActivé: Bool {
        get {
            access(keyPath: \.briefingActivé)
            return !défauts.bool(forKey: Clés.briefingCoupé)
        }
        set {
            withMutation(keyPath: \.briefingActivé) { défauts.set(!newValue, forKey: Clés.briefingCoupé) }
            Task { await programmerBriefings() }
        }
    }

    /// Rassemble habitudes sportives et prévision, puis met à jour la carte et les notifications.
    /// Appelé en dernier : rien ici ne doit retarder l'objectif ni les rappels.
    private func préparerBriefings(enArrièrePlan: Bool) async {
        let aujourdhui = Calendar.current.startOfDay(for: .now)
        if séancesRécentes?.jour != aujourdhui,
           let début = Calendar.current.date(byAdding: .day, value: -7 * BriefingMatin.semaines, to: aujourdhui) {
            séancesRécentes = (await healthKit.séancesPassées(depuis: début), aujourdhui)
        }
        // Une séance déjà faite aujourd'hui est dans l'objectif : elle n'est plus à annoncer.
        let séance = (dernièreÉnergie ?? 0) > 0 ? nil : séanceProbable(aujourdhui)
        briefing = préparerBriefing(météo: météoCachéeValide(fenêtre: nil)?.snapshot, séance: séance)
        // Hors du premier plan, pas de GPS : on garde la prévision déjà relevée.
        if !enArrièrePlan { await rafraîchirPrévisionMétéo() }
        prochaineSéance = séanceÀVenir(maintenant: .now)
        await programmerBriefings()
    }

    // MARK: Séance et transpiration

    private func séanceÀVenir(maintenant: Date) -> SéanceÀVenir? {
        let cal = Calendar.current
        for j in 0...Self.joursBriefing {
            // Déjà fait du sport aujourd'hui : la séance habituelle est passée.
            if j == 0, (dernièreÉnergie ?? 0) > 0 { continue }
            guard let jour = cal.date(byAdding: .day, value: j, to: cal.startOfDay(for: maintenant)),
                  let s = séanceProbable(jour),
                  let date = cal.date(bySettingHour: s.minute / 60, minute: s.minute % 60, second: 0, of: jour),
                  date > maintenant else { continue }
            let ressenti = j == 0 ? ressentiDuJour
                : prévisionCache?.jours.first { cal.isDate($0.date, inSameDayAs: jour) }?.apparentTemperatureC
            // Arrondie au quart d'heure, comme le réglage du plan.
            let durée = s.durée > 0 ? Int((Double(s.durée) / 15).rounded()) * 15 : 60
            return SéanceÀVenir(date: date, minutes: min(max(durée, PlanSéance.durées.lowerBound), PlanSéance.durées.upperBound),
                                ressentiC: ressenti)
        }
        return nil
    }

    /// Ressenti maximal du jour, s'il a été relevé.
    var ressentiDuJour: Double? { météoCachéeValide(fenêtre: nil)?.snapshot.apparentTemperatureC }

    /// Dernier poids connu : dernier test, sinon celui du profil.
    var poidsConnu: Double { transpiration.mesures.first?.aprèsKg ?? profilCourant().bodyWeightKg }

    /// Volume réellement bu depuis `date`, toutes boissons (sans coefficient d'hydratation).
    func buDepuis(_ date: Date) -> Int {
        let logs = (try? modelContext.fetch(FetchDescriptor<HydrationLog>(predicate: #Predicate { $0.loggedAt >= date }))) ?? []
        return logs.reduce(0) { $0 + $1.amountML }
    }

    // MARK: Urines

    /// Clôt le recueil en cours. Rend le problème qui empêche de l'exploiter ; le recueil reste alors ouvert.
    func terminerRecueil() -> RecueilUrine.Problème? {
        guard let enCours = urine.enCours else { return nil }
        let début = enCours.début
        let passages = RecueilUrine.retenus(enCours.passages, début: début)
        let fin = passages.last?.date ?? début
        let logs = (try? modelContext.fetch(FetchDescriptor<HydrationLog>(
            predicate: #Predicate { $0.loggedAt >= début && $0.loggedAt <= fin }))) ?? []
        let jour = Calendar.current.startOfDay(for: début)
        let objectif = try? modelContext.fetch(FetchDescriptor<DailyGoal>(predicate: #Predicate { $0.date == jour })).first?.totalML
        let recueil = RecueilUrine(début: début, fin: fin, passages: passages,
                                   bu: clampedDayTotal(logs.reduce(0) { $0 + $1.effectiveML }), objectif: objectif ?? 0,
                                   apport: profilCourant().renalBonusEffectifML)
        if let problème = recueil.problème { return problème }
        urine.terminer(recueil)
        return nil
    }

    /// Rassemble ce que le médecin veut voir. Lit les prises de la période : à n'appeler que sur demande.
    func rapportRénal(jours: Int) throws -> RapportRénal {
        let maintenant = Date.now
        let cal = Calendar.current
        let début = cal.date(byAdding: .day, value: -jours, to: cal.startOfDay(for: maintenant)) ?? .distantPast
        let objectifs = try modelContext.fetch(FetchDescriptor<DailyGoal>(predicate: #Predicate { $0.date >= début }))
        let prises = try modelContext.fetch(FetchDescriptor<HydrationLog>(predicate: #Predicate { $0.loggedAt >= début }))
        return RapportRénal(nombreJours: jours, totaux: objectifs.map(\.totalDaté),
                            prises: prises.map { (date: $0.loggedAt, boisson: $0.drink, ml: $0.amountML) },
                            recueils: urine.recueils, maintenant: maintenant, calendar: cal)
    }

    /// Durée de sport enregistrée dans Santé depuis `date`, ou nil.
    func minutesDeSéance(depuis date: Date) async -> Int? {
        let total = await healthKit.séancesPassées(depuis: date).reduce(0) { $0 + $1.minutes }
        return total > 0 ? total : nil
    }

    private func séanceProbable(_ jour: Date) -> SéanceProbable? {
        BriefingMatin.séanceProbable(le: jour, historique: séancesRécentes?.séances ?? [])
    }

    private func préparerBriefing(météo: WeatherSnapshot?, séance: SéanceProbable?) -> Briefing? {
        let profil = profilCourant()
        guard let sexe = profil.sexe else { return nil }
        return BriefingMatin.préparer(entrées: entrées(profil, sexe: sexe, énergie: 0, météo: nil),
                                      météo: météo, séance: séance)
    }

    /// Matins encore à venir, celui d'aujourd'hui compris : programmer efface les précédents, un réveil
    /// de l'app entre minuit et l'aube supprimait donc le briefing du matin même.
    nonisolated static func matinsÀVenir(minute: Int, maintenant: Date, calendar cal: Calendar = .current) -> [Date] {
        (0...joursBriefing).compactMap { j in
            guard let jour = cal.date(byAdding: .day, value: j, to: cal.startOfDay(for: maintenant)),
                  let heure = cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: jour),
                  heure > maintenant else { return nil }
            return heure
        }
    }

    /// Programme les prochains matins, une demi-heure après le réveil habituel. Un jour sans chaleur
    /// ni séance reste silencieux. Ne relit rien de Santé ni de la météo.
    private func programmerBriefings() async {
        guard briefingActivé, profilCourant().remindersEnabled, rappelsAdaptatifsDébloqués() else {
            await notifications.programmerBriefings([])
            return
        }
        let cal = Calendar.current
        let aujourdhui = cal.startOfDay(for: .now)
        let minute = fenêtre.réveilMin + 30
        let briefings = Self.matinsÀVenir(minute: minute, maintenant: .now).compactMap { heure -> BriefingProgrammé? in
            let ceJour = cal.isDate(heure, inSameDayAs: aujourdhui)
            if ceJour, rappelsCoupésAujourdhui { return nil }
            let prévue = prévisionCache?.jours.first { cal.isDate($0.date, inSameDayAs: heure) }
                .map { WeatherSnapshot(apparentTemperatureC: $0.apparentTemperatureC) }
            let météo = ceJour ? météoCachéeValide(fenêtre: nil)?.snapshot ?? prévue : prévue
            // Séance déjà faite aujourd'hui : elle n'est plus à annoncer.
            let séance = ceJour && (dernièreÉnergie ?? 0) > 0 ? nil : séanceProbable(heure)
            guard let b = préparerBriefing(météo: météo, séance: séance), b.estUtile(à: minute)
            else { return nil }
            return BriefingProgrammé(date: heure, corps: b.phrase)
        }
        await notifications.programmerBriefings(briefings)
    }

    /// Rafraîchit `prévisionMétéo` (J+1…J+3), pour les Analyses et le briefing du matin. Best-effort
    /// et silencieuse : une localisation/réseau indisponible laisse simplement la carte masquée.
    func rafraîchirPrévisionMétéo() async {
        // Du jour même : relevée avant minuit, son « demain » serait aujourd'hui.
        if let cache = prévisionCache, Calendar.current.isDateInToday(cache.capturéeÀ),
           Date.now.timeIntervalSince(cache.capturéeÀ) < Self.fenêtrePrévision {
            prévisionMétéo = cache.jours
            return
        }
        var position = dernièresCoordonnées
        if position == nil { position = await location.coordonnéesActuelles() }
        guard let coords = position else { return }
        guard let jours = await weather.prévisionTroisJours(latitude: coords.latitude, longitude: coords.longitude) else { return }
        prévisionCache = (jours, .now)
        prévisionMétéo = jours
    }

    /// Météo du jour avec cache (≤ 30 min, même jour) en mémoire ET persistant : évite un fix GPS
    /// + un appel réseau même au démarrage à froid si on a relevé la météo récemment.
    private func météoActuelle(autoriserGPS: Bool = true) async
        -> (snapshot: WeatherSnapshot?, localisationOK: Bool, capturéeÀ: Date?) {
        // Sans GPS (réveil en arrière-plan), on accepte la météo relevée plus tôt dans la journée
        // au lieu d'exiger 30 min de fraîcheur : sinon le recalcul perdrait le bonus météo et
        // **baisserait** l'objectif du jour — une régression pire que le bonus légèrement daté.
        if let cache = météoCachéeValide(fenêtre: autoriserGPS ? Self.fenêtreMétéo : nil) {
            return (cache.snapshot, true, cache.capturéeÀ)
        }
        guard autoriserGPS else { return (nil, false, nil) }
        guard let coords = await location.coordonnéesActuelles() else { return (nil, false, nil) }
        dernièresCoordonnées = coords
        let snapshot = await weather.météoDuJour(latitude: coords.latitude, longitude: coords.longitude)
        if let snapshot {
            let capturéeÀ = mémoriserMétéo(snapshot)
            return (snapshot, true, capturéeÀ)
        }
        return (nil, true, nil)
    }

    /// Cache météo valide (mémoire en priorité, puis UserDefaults), ou nil si périmé/absent.
    /// `fenêtre` = âge maximal accepté ; `nil` = n'importe quel relevé du jour (arrière-plan).
    private func météoCachéeValide(fenêtre: TimeInterval?)
        -> (snapshot: WeatherSnapshot, capturéeÀ: Date)? {
        if let cache = météoCache, météoFraîche(cache.capturéeÀ, fenêtre: fenêtre) { return cache }
        let d = défauts
        if let capturée = d.object(forKey: Clés.météoDate) as? Date, météoFraîche(capturée, fenêtre: fenêtre) {
            // `object(as: Double?)` distingue « altitude absente » de « niveau de la mer (0 m) ».
            let altitude = d.object(forKey: Clés.météoAltitude) as? Double
            let snap = WeatherSnapshot(apparentTemperatureC: d.double(forKey: Clés.météoRessentie),
                                       altitudeM: altitude)
            météoCache = (snap, capturée)   // réhydrate le cache mémoire
            return (snap, capturée)
        }
        return nil
    }

    /// Règle pure, testée dans WelloKit (`météoUtilisable`) : la tolérance à la journée entière
    /// en arrière-plan est ce qui empêche un recalcul de nuit de perdre le bonus météo.
    private func météoFraîche(_ date: Date, fenêtre: TimeInterval?) -> Bool {
        météoUtilisable(capturéeÀ: date, maintenant: .now, fenêtre: fenêtre)
    }

    @discardableResult
    private func mémoriserMétéo(_ snap: WeatherSnapshot) -> Date {
        let maintenant = Date.now
        météoCache = (snap, maintenant)
        let d = défauts
        d.set(snap.apparentTemperatureC, forKey: Clés.météoRessentie)
        if let altitude = snap.altitudeM {
            d.set(altitude, forKey: Clés.météoAltitude)
        } else {
            d.removeObject(forKey: Clés.météoAltitude)
        }
        d.set(maintenant, forKey: Clés.météoDate)
        return maintenant
    }

    /// Importe les prises d'eau saisies hors Wello (Watch, autres apps) en HydrationLog,
    /// dédupliquées par UUID HealthKit. SwiftData reste l'unique source de vérité du consommé.
    private func importerEauHealthKit() async -> Int {
        let début = Calendar.current.startOfDay(for: .now)
        let externes = await healthKit.prisesEauExternes(depuis: début)
        guard !externes.isEmpty else { return 0 }

        // Borné à la plus ancienne prise lue, inutile de charger tout l'historique importé. Pas à
        // minuit : Santé rend aussi un échantillon commencé la veille, réimporté sinon à chaque fois.
        let borne = externes.map(\.date).min().map { min($0, début) } ?? début
        let descripteur = FetchDescriptor<HydrationLog>(
            predicate: #Predicate { $0.healthKitUUID != nil && $0.loggedAt >= borne }
        )
        let déjàImportés = Set((try? modelContext.fetch(descripteur))?.compactMap(\.healthKitUUID) ?? [])
        let pierres = pierresTombales   // imports supprimés à ne pas ressusciter

        var ajoutés = 0
        for prise in externes where !déjàImportés.contains(prise.id) && !pierres.contains(prise.id) {
            modelContext.insert(HydrationLog(amountML: prise.ml, loggedAt: prise.date,
                                             source: "healthkit", healthKitUUID: prise.id,
                                             drinkType: prise.drink.rawValue,
                                             coefficient: prise.coefficient))
            ajoutés += 1
            // `propagerChangement` ne resynchronise qu'aujourd'hui.
            if prise.date < début { écrireConsommé(consommé(du: prise.date), dans: prise.date) }
        }
        return ajoutés
    }

    /// Détecte un workout fraîchement terminé (< 1h) et déclenche un rappel post-séance,
    /// sans re-notifier deux fois la même séance (dédup via UserDefaults).
    private func détecterPostSéance() async {
        guard let fin = await healthKit.dernierWorkoutTerminé() else { return }
        guard fin > Date.now.addingTimeInterval(-3600) else { return }   // terminé dans la dernière heure

        let clé = Clés.dernierPostSéance
        if let déjàNotifié = défauts.object(forKey: clé) as? Date, déjàNotifié >= fin {
            return
        }
        guard RappelPostSéance.estOpportun(maintenant: .now, coupéAujourdhui: rappelsCoupésAujourdhui,
                                           objectifAtteint: consomméAujourdhui >= (breakdown?.totalML ?? .max),
                                           fenêtre: journéeRéglée ?? .défaut)
        else { return }
        await notifications.programmerRappelPostSéance()
        défauts.set(fin, forKey: clé)
    }

    /// Action « Plus tard » : reprogramme un rappel dans 1h.
    func snoozerRappels() async {
        await notifications.programmerSnooze()
    }

    /// Coupe tous les rappels jusqu'à demain (bouton cloche de l'accueil). Persisté : un log
    /// ou un refresh qui suit dans la même journée ne doit pas silencieusement les reprogrammer.
    func couperRappelsAujourdhui() async {
        défauts.set(Date.now, forKey: Clés.rappelsCoupésDate)
        rappelsCoupésAujourdhui = true
        await notifications.désactiverPourLaJournée()
        // Ne repose que les jours suivants : « coupé aujourd'hui » ne veut pas dire « pour toujours ».
        if let objectif = breakdown?.totalML { await planifierSelonPalier(objectifML: objectif) }
        await programmerBriefings()
    }

    /// Réactive les rappels coupés pour aujourd'hui et les replanifie immédiatement.
    func réactiverRappelsAujourdhui() async {
        défauts.removeObject(forKey: Clés.rappelsCoupésDate)
        rappelsCoupésAujourdhui = false
        await refreshToday(force: true)
    }

    /// Annule les rappels déjà programmés, sans poser la coupure « pour aujourd'hui » (utilisé
    /// quand l'utilisateur désactive les rappels intelligents globalement au Profil ; distinct
    /// du bouton cloche pour ne pas bloquer une réactivation le jour même).
    func annulerRappelsProgrammés() async {
        await notifications.annulerTout()
    }

    /// Enregistre une prise (eau ou autre boisson) : SwiftData (source de vérité) + écriture
    /// HealthKit de l'hydratation effective positive (une boisson à effectif ≤ 0 n'écrit rien).
    /// `date` rattrape une prise oubliée, aujourd'hui ou un jour passé ; `nil` = maintenant.
    func log(ml: Int, drink: DrinkType = .water, coefficient: Double = 1.0, date: Date? = nil,
             source: String = "app") async {
        let maintenant = Date.now
        let heure = min(date ?? maintenant, maintenant)
        let entrée = HydrationLog(amountML: ml, loggedAt: heure, source: source,
                                  drinkType: drink.rawValue, coefficient: coefficient)
        modelContext.insert(entrée)
        if heure < maintenant { rattrapage = (entrée, maintenant) }
        amorcerJour()   // action de notification le lendemain, app jamais rouverte
        // Avant l'écriture Santé : l'accueil réagit à l'insertion (jauge, fête d'objectif) et doit
        // lire une série déjà à jour — l'UUID d'échantillon posé plus bas n'affecte rien de tout ça.
        propagerChangement(jourTouché: heure)

        await écrireDansSanté(entrée)

        if let objectif = breakdown?.totalML {
            await planifierSelonPalier(objectifML: objectif)
        }
    }

    /// Prise demandée par le widget, Siri ou le Centre de contrôle : même chemin qu'une saisie dans
    /// l'app. Enregistrée sans attendre la sauvegarde automatique, car l'app, réveillée sans
    /// interface, peut être suspendue juste après. Renvoie le total du jour.
    func enregistrerPriseExterne(ml: Int) async throws -> Int {
        // La source « widget » fait réessayer l'écriture dans Santé si l'appareil est verrouillé.
        await log(ml: ml, source: "widget")
        try modelContext.save()   // échec signalé à Siri ou au widget plutôt que passé sous silence
        return consomméAujourdhui
    }

    /// Corrige une prise (volume, boisson, heure) sans la changer de jour. Santé ne sait pas modifier
    /// un échantillon : l'ancien est supprimé, un nouveau est écrit. Sans effet sur une prise importée
    /// de Santé, qui appartient à une autre app.
    func modifier(_ prise: HydrationLog, ml: Int, drink: DrinkType, coefficient: Double, date: Date) async {
        guard !prise.isDeleted, prise.modelContext != nil, prise.source != "healthkit" else { return }
        let ancienML = max(0, prise.effectiveML)
        let ancienneDate = prise.loggedAt
        prise.amountML = ml
        prise.drinkType = drink.rawValue
        prise.coefficient = coefficient
        prise.loggedAt = min(date, .now)
        propagerChangement(jourTouché: ancienneDate)

        if max(0, prise.effectiveML) != ancienML || prise.loggedAt != ancienneDate {
            let ancienUUID = prise.healthSampleUUID
            prise.healthSampleUUID = nil
            if ancienUUID != nil || ancienML > 0 {
                await healthKit.supprimerEau(uuid: ancienUUID, ml: ancienML, date: ancienneDate)
            }
            if !prise.isDeleted, prise.modelContext != nil { await écrireDansSanté(prise) }
        }
        if let objectif = breakdown?.totalML {
            await planifierSelonPalier(objectifML: objectif)
        }
    }

    /// Écrit une prise dans Santé et retient l'échantillon créé. Si la prise est supprimée ou
    /// corrigée pendant l'écriture (« Annuler » juste après un ajout), l'échantillon est retiré.
    private func écrireDansSanté(_ prise: HydrationLog) async {
        let ml = prise.effectiveML
        let date = prise.loggedAt
        guard ml > 0, let uuid = await healthKit.écrireEau(ml: ml, date: date) else { return }
        if prise.isDeleted || prise.modelContext == nil || prise.healthSampleUUID != nil
            || prise.effectiveML != ml || prise.loggedAt != date {
            await healthKit.supprimerEau(uuid: uuid, ml: ml, date: date)
        } else {
            prise.healthSampleUUID = uuid
            sauvegarder()   // perdu, l'échantillon serait écrit une 2ᵉ fois et ne pourrait plus être retiré
        }
    }

    /// Prises saisies par le widget, Siri ou le Centre de contrôle : l'extension n'a pas accès à
    /// Santé, c'est donc l'app qui les y écrit à son réveil suivant.
    private func écrirePrisesDuWidgetDansSanté() async {
        guard !synchroSantéEnCours else { return }
        synchroSantéEnCours = true
        defer { synchroSantéEnCours = false }
        let limite = Date.now.addingTimeInterval(-Self.retardSantéMax)
        let descripteur = FetchDescriptor<HydrationLog>(predicate: #Predicate {
            $0.source == "widget" && $0.healthSampleUUID == nil && $0.loggedAt >= limite
        })
        for prise in (try? modelContext.fetch(descripteur)) ?? [] where prise.modelContext != nil {
            await écrireDansSanté(prise)
        }
    }

    /// Prise visée par « Annuler » : la dernière **saisie**. Une prise rattrapée à 9 h et ajoutée à
    /// l'instant passe donc avant celle de 14 h.
    func priseAnnulable(parmi prises: [HydrationLog]) -> HydrationLog? {
        func instant(_ p: HydrationLog) -> Date {
            if let rattrapage, rattrapage.prise === p { return rattrapage.saisieÀ }
            return p.loggedAt
        }
        return prises.max { instant($0) < instant($1) }
    }

    /// Annule la dernière prise saisie pour aujourd'hui : retire le HydrationLog (la jauge baisse)
    /// et supprime l'échantillon correspondant dans Santé.app. No-op s'il n'y a aucune prise.
    func annulerDernièrePrise() async {
        let début = Calendar.current.startOfDay(for: .now)
        let descripteur = FetchDescriptor<HydrationLog>(predicate: #Predicate { $0.loggedAt >= début })
        guard let dernière = priseAnnulable(parmi: (try? modelContext.fetch(descripteur)) ?? []) else { return }
        await supprimer(dernière)
    }

    /// Supprime une prise précise (depuis le détail d'un jour) : SwiftData + Santé (si saisie
    /// dans Wello) + replanification des rappels.
    func supprimer(_ log: HydrationLog) async {
        let effectif = max(0, log.effectiveML)
        let date = log.loggedAt
        let source = log.source
        let sampleUUID = log.healthSampleUUID
        let importUUID = log.healthKitUUID
        if let id = log.watchUUID { marquerSupprimée(id) }
        if rattrapage?.prise === log { rattrapage = nil }
        modelContext.delete(log)
        propagerChangement(jourTouché: date)
        await nettoyerSantéAprèsSuppression(source: source, healthSampleUUID: sampleUUID,
                                            healthKitUUID: importUUID, effectif: effectif, date: date)
        if let objectif = breakdown?.totalML {
            await planifierSelonPalier(objectifML: objectif)
        }
    }

    /// Après suppression d'une prise : retire l'échantillon Santé si Wello l'a écrit (par UUID,
    /// sinon repli montant+date), et pose une **pierre tombale** si c'était un import externe —
    /// sinon il serait réimporté le jour même par `importerEauHealthKit`.
    private func nettoyerSantéAprèsSuppression(source: String, healthSampleUUID: UUID?,
                                               healthKitUUID: UUID?, effectif: Int, date: Date) async {
        if source == "healthkit" {
            if let ext = healthKitUUID { ajouterPierreTombale(ext) }
            return   // échantillon d'une autre source : pas à nous de le supprimer
        }
        // Prise écrite par Wello (app ou watch) : suppression précise si l'UUID est connu.
        if healthSampleUUID != nil || effectif > 0 {
            await healthKit.supprimerEau(uuid: healthSampleUUID, ml: effectif, date: date)
        }
    }

    /// Replanifie les rappels selon le palier : `plus` (avec assez de données) → adaptatif ;
    /// sinon (gratuit ou cold-start) → rappels fixes existants. No-op si rappels désactivés.
    private func planifierSelonPalier(objectifML: Int) async {
        guard profilCourant().remindersEnabled else { return }
        // Bilan hebdomadaire (dimanche soir), récurrent et idempotent — tant que les rappels sont actifs.
        await notifications.programmerBilanHebdomadaire()
        // Coupure « pour aujourd'hui » : les jours suivants sont posés, pas ceux du jour (un log ou
        // un refresh qui suit ne doit pas silencieusement les ressusciter avant demain).
        let muet = rappelsCoupésAujourdhui
        let consommé = consomméAujourdhui
        let objectifAtteint = consommé >= objectifML

        if rappelsAdaptatifsDébloqués() {
            let historique = historiquePrises()
            if planner.aAssezDeDonnées(historique) {
                let fenêtre = await fenêtreÉveilCourante(historique: historique)
                let heures = muet ? [] : planner.planRappels(historique: historique, fenêtre: fenêtre,
                                                 now: .now, objectifAtteint: objectifAtteint)
                étatRappels = ÉtatRappels(mode: .adaptatif, fenêtre: fenêtre)
                await notifications.planifierRappelsAdaptatifs(auxHeures: heures,
                                                               minutesSuivantes: planner.minutesHabituelles(
                                                                   historique: historique, fenêtre: fenêtre),
                                                               objectifML: objectifML,
                                                               consomméML: consommé,
                                                               fenêtre: fenêtre)
                return
            }
            étatRappels = ÉtatRappels(mode: .apprentissage, fenêtre: nil)
        } else {
            étatRappels = ÉtatRappels(mode: .fixe, fenêtre: nil)
        }
        await notifications.planifierRappels(objectifML: objectifML, consomméML: consommé, muetAujourdhui: muet,
                                             fenêtre: journéeRéglée ?? .défaut)
    }

    /// Prises des `joursHistoire` jours précédents (today exclu), groupées par jour en
    /// minutes depuis minuit. Sert d'apprentissage des trous habituels.
    private func historiquePrises() -> [JourDePrises] {
        let cal = Calendar.current
        let finExclue = cal.startOfDay(for: .now)
        guard let début = cal.date(byAdding: .day, value: -AdaptiveReminderPlanner.joursHistoire, to: finExclue)
        else { return [] }
        let descripteur = FetchDescriptor<HydrationLog>(
            predicate: #Predicate { $0.loggedAt >= début && $0.loggedAt < finExclue }
        )
        let logs = (try? modelContext.fetch(descripteur)) ?? []
        let parJour = Dictionary(grouping: logs) { cal.startOfDay(for: $0.loggedAt) }
        return parJour.values.map { duJour in
            JourDePrises(minutesDePrise: duJour.map {
                let c = cal.dateComponents([.hour, .minute], from: $0.loggedAt)
                return (c.hour ?? 0) * 60 + (c.minute ?? 0)
            })
        }
    }

    /// Fenêtre d'éveil : réglage → sommeil HealthKit → historique → défaut.
    private func fenêtreÉveilCourante(historique: [JourDePrises]) async -> FenêtreÉveil {
        if let journéeRéglée { return journéeRéglée }
        let cal = Calendar.current
        let début = cal.date(byAdding: .day, value: -AdaptiveReminderPlanner.joursHistoire, to: .now) ?? .now
        let périodes: [PériodeSommeil]
        if let lu = sommeilLu, Date.now.timeIntervalSince(lu.à) < Self.fenêtreSommeil {
            périodes = lu.périodes
        } else {
            périodes = await healthKit.périodesSommeil(depuis: début)
            sommeilLu = (périodes, .now)
        }
        if let f = planner.fenêtreDepuisSommeil(périodes) { return f }
        if let f = planner.fenêtreDepuisHistorique(historique) { return f }
        return .défaut
    }

    /// Somme des prises d'eau d'un jour donné (toutes sources), bornée à ≥ 0. Seul point qui
    /// agrège les `HydrationLog` : tout le reste lit `consomméAujourdhui` ou `DailyGoal.consumedML`.
    private func consommé(du jour: Date) -> Int { prises(du: jour).total }

    private func prises(du jour: Date) -> (total: Int, dernière: Date?) {
        let cal = Calendar.current
        let début = cal.startOfDay(for: jour)
        guard let fin = cal.date(byAdding: .day, value: 1, to: début) else { return (0, nil) }
        let descripteur = FetchDescriptor<HydrationLog>(
            predicate: #Predicate { $0.loggedAt >= début && $0.loggedAt < fin }
        )
        let logs = (try? modelContext.fetch(descripteur)) ?? []
        return (clampedDayTotal(logs.reduce(0) { $0 + $1.effectiveML }), logs.map(\.loggedAt).max())
    }

    /// Efface le **suivi** : prises, objectifs et caches locaux. Le profil (sexe, réglages,
    /// montants rapides) survit — l'objectif du jour est donc immédiatement recalculé et l'app
    /// reste utilisable telle quelle, sans repasser par l'onboarding. C'est le geste courant
    /// (« je repars d'une page blanche »), distinct de la remise à zéro complète.
    func effacerHistorique(dansSantéAussi: Bool) async {
        await effacer(profilCompris: false, dansSantéAussi: dansSantéAussi)
    }

    /// Remise à zéro complète : le suivi **et** le profil. L'app repart sur l'onboarding (sexe non
    /// renseigné). C'est le geste « je rends l'appareil / je quitte Wello ». Les achats Wello+ et
    /// les préférences d'affichage survivent : ce ne sont pas des données de suivi.
    func effacerToutesLesDonnées(dansSantéAussi: Bool) async {
        await effacer(profilCompris: true, dansSantéAussi: dansSantéAussi)
    }

    /// `dansSantéAussi` supprime les prises d'eau que **Wello** a écrites dans Santé.app — jamais
    /// celles des autres apps, que HealthKit protège de toute façon.
    private func effacer(profilCompris: Bool, dansSantéAussi: Bool) async {
        tâcheRecalcul?.cancel()
        if dansSantéAussi { await healthKit.supprimerToutesNosPrisesEau() }

        // Les prises saisies dans d'AUTRES apps restent dans Santé (ce ne sont pas les nôtres à
        // supprimer) : sans pierres tombales, le prochain refresh les réimporterait aussitôt et
        // l'historique « effacé » se repeuplerait sous les yeux de l'utilisateur.
        let externesDuJour = await healthKit.prisesEauExternes(
            depuis: Calendar.current.startOfDay(for: .now))

        // Une prise du poignet que la montre croit encore en attente ne doit pas revenir.
        let limite = Date.now.addingTimeInterval(-PriseWatch.retardLivraisonMax)
        let duPoignet = FetchDescriptor<HydrationLog>(predicate: #Predicate { $0.loggedAt >= limite && $0.watchUUID != nil })
        for id in ((try? modelContext.fetch(duPoignet)) ?? []).compactMap(\.watchUUID) { marquerSupprimée(id) }

        // Sauvegardé d'abord : l'effacement en bloc ne voit que ce qui est déjà dans la base.
        sauvegarder()
        try? modelContext.delete(model: HydrationLog.self)
        try? modelContext.delete(model: DailyGoal.self)
        if profilCompris { try? modelContext.delete(model: UserProfile.self) }
        sauvegarder()

        // Pas depuis un test ou une preview : ces fichiers sont ceux de l'app.
        if défauts === UserDefaults.standard {
            WelloShared.supprimerCopiesAnciennes()
            HydrationExporter.nettoyer()
        }

        let defaults = défauts
        for clé in Clés.donnéesDeSuivi { defaults.removeObject(forKey: clé) }
        if profilCompris {
            defaults.removeObject(forKey: Clés.onboardingFait)
            enregistrerJournée(nil)
        }
        for prise in externesDuJour { ajouterPierreTombale(prise.id) }

        météoCache = nil
        prévisionCache = nil
        prévisionMétéo = nil
        briefing = nil
        prochaineSéance = nil
        transpiration.effacer()
        urine.effacer(cibleComprise: profilCompris)
        rattrapage = nil
        sommeilLu = nil
        dernierRefresh = nil
        jourObjectif = nil
        météoIndisponible = false
        rappelsCoupésAujourdhui = false
        étatServices = ÉtatServices()
        étatRappels = ÉtatRappels()
        étatSources = ÉtatSourcesHydratation()

        await notifications.annulerTout()

        if profilCompris {
            // Plus d'objectif : la Live Activity se termine, widgets et Watch repartent à vide.
            breakdown = nil
            propagerChangement()
        } else {
            // Le profil est intact : on recrée aussitôt l'objectif du jour (et ses rappels).
            await refreshToday(force: true)
        }
    }

    /// Fusionne une sauvegarde, puis recalcule la journée. En cas d'échec, la base est laissée telle
    /// qu'elle était.
    func restaurer(_ s: Sauvegarde) async throws -> SauvegardeService.Bilan {
        tâcheRecalcul?.cancel()
        try modelContext.save()   // point de retour : `rollback` ne doit défaire que la fusion
        let bilan: SauvegardeService.Bilan
        do {
            bilan = try SauvegardeService.fusionner(s, dans: modelContext, profil: profilCourant())
        } catch {
            modelContext.rollback()
            throw error
        }
        transpiration.fusionner(s.transpiration ?? [])
        urine.fusionner(s.urine ?? [])
        if let cible = s.profil?.cibleUrine { urine.cibleML = cible }
        if let journée = FenêtreÉveil.réglée(s.profil?.journée) { enregistrerJournée(journée) }
        propagerChangement()
        if !profilCourant().remindersEnabled { await notifications.annulerTout() }
        await refreshToday(force: true)
        return bilan
    }

    /// Reprend ce qui a été saisi sur la base de repli en mémoire (`Assemblage`). Le profil n'est repris
    /// que si celui-ci n'est pas renseigné ; les objectifs, provisoires, sont recalculés.
    func reprendre(depuis repli: ModelContext) {
        do {
            var s = try SauvegardeService.contenu(de: repli, coefficients: [:])
            s.jours = []
            if profilCourant().sexe != nil || s.profil?.sexe == nil { s.profil = nil }
            guard !s.prises.isEmpty || s.profil != nil else { return }
            try modelContext.save()   // point de retour du `rollback`
            _ = try SauvegardeService.fusionner(s, dans: modelContext, profil: profilCourant())
        } catch {
            modelContext.rollback()
            WelloLog.données.error("reprise de la base de repli échouée : \(error.localizedDescription, privacy: .public)")
        }
        propagerChangement()
    }

    /// Recharge toutes les timelines de widget : à appeler après tout changement du consommé
    /// ou de l'objectif du jour.
    private func rechargerWidgets() {
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Tout ce dont dépend l'affichage des widgets.
    private struct ContenuWidgets: Equatable {
        let jour: Date
        let objectif: GoalBreakdown?
        let consomméML: Int
        let dernièrePrise: Date?
        let quickAdds: [Int]
        let fenêtre: FenêtreÉveil
        let thème: AppTheme
    }

    /// Un recalcul se termine souvent sur les mêmes chiffres : ne réveille alors pas l'extension.
    private func rechargerWidgetsSiChangés(jour: Date, dernièrePrise: Date?) {
        let contenu = ContenuWidgets(jour: jour, objectif: breakdown, consomméML: consomméAujourdhui,
                                     dernièrePrise: dernièrePrise, quickAdds: profilCourant().quickAdds,
                                     fenêtre: fenêtre, thème: WelloTheme.current)
        guard contenu != widgetsPubliés else { return }
        // Sauvegarde échouée : les widgets relisent l'ancienne base, il faudra les relancer.
        widgetsPubliés = modelContext.hasChanges ? nil : contenu
        rechargerWidgets()
    }

    /// Point de passage unique après toute mutation du consommé ou de l'objectif du jour :
    /// consommé mémoïsé, colonne `consumedML` des jours touchés, série, widgets, Watch et
    /// Live Activity repartent ensemble.
    ///
    /// - Parameter jourTouché: jour d'une prise supprimée ailleurs qu'aujourd'hui (détail d'un
    ///   jour passé) — son `DailyGoal` doit être resynchronisé lui aussi.
    private func propagerChangement(jourTouché: Date? = nil) {
        let cal = Calendar.current
        let aujourdhui = cal.startOfDay(for: .now)
        let duJour = prises(du: aujourdhui)
        consomméAujourdhui = duJour.total
        écrireConsommé(consomméAujourdhui, dans: aujourdhui)
        if let jourTouché, !cal.isDate(jourTouché, inSameDayAs: aujourdhui) {
            let jour = cal.startOfDay(for: jourTouché)
            écrireConsommé(consommé(du: jour), dans: jour)
        }
        rafraîchirSérie()
        sauvegarder()        // avant les widgets, qui relisent la base
        rechargerWidgetsSiChangés(jour: aujourdhui, dernièrePrise: duJour.dernière)
        pousserSnapshotWatchSiChangé()
        rafraîchirLiveActivité()
    }

    /// N'attend pas la sauvegarde automatique : réveillée par une notification, la montre ou Santé, l'app
    /// peut être suspendue avant elle, et la prise serait perdue.
    private func sauvegarder() {
        guard modelContext.hasChanges else { return }
        do {
            try modelContext.save()
        } catch {
            WelloLog.données.error("sauvegarde de la base échouée : \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Répercute un changement de thème hors de l'app (widgets, montre, Live Activity).
    func thèmeChangé() {
        rechargerWidgets()
        pousserSnapshotWatch()
        rafraîchirLiveActivité()
    }

    /// Persiste le consommé d'un jour sur son `DailyGoal`. No-op si ce jour n'a pas d'objectif :
    /// l'historique et les analyses n'affichent que les jours qui en ont un.
    private func écrireConsommé(_ ml: Int, dans jour: Date) {
        let début = Calendar.current.startOfDay(for: jour)
        let descripteur = FetchDescriptor<DailyGoal>(predicate: #Predicate { $0.date == début })
        guard let goal = try? modelContext.fetch(descripteur).first, goal.consumedML != ml else { return }
        goal.consumedML = ml
    }

    /// Recalcule la série d'objectifs atteints : jours passés contigus au calendrier (depuis les `DailyGoal`,
    /// qui portent désormais leur propre consommé), plus aujourd'hui s'il est atteint. Lue par
    /// tranches, du plus récent au plus ancien, et bornée à `joursSérie` : la plupart des séries tiennent
    /// dans la première, inutile de charger plus d'un an d'objectifs à chaque verre.
    private func rafraîchirSérie() {
        let cal = Calendar.current
        let aujourdhui = cal.startOfDay(for: .now)
        guard let horizon = cal.date(byAdding: .day, value: -Self.joursSérie, to: aujourdhui) else { return }

        var objectifsPassés = FetchDescriptor<DailyGoal>(
            predicate: #Predicate { $0.date >= horizon && $0.date < aujourdhui },
            sortBy: [SortDescriptor(\.date, order: .reverse)])
        var tranche = 30
        var série = 0
        while true {
            objectifsPassés.fetchLimit = tranche
            let passés = ((try? modelContext.fetch(objectifsPassés)) ?? []).map(\.totalDaté)
            série = HydrationStats.currentStreak(passés, aujourdhui: aujourdhui)
            // Interrompue dans la tranche, ou plus rien à lire au-delà.
            if série < passés.count || passés.count < tranche { break }
            tranche *= 4
        }

        let objectifDuJour = breakdown?.totalML ?? 0
        let atteintAujourdhui = objectifDuJour > 0 && consomméAujourdhui >= objectifDuJour
        sérieCourante = série + (atteintAujourdhui ? 1 : 0)
    }

    /// Construit le mirroir d'état destiné à la Watch à partir de l'objectif/consommé du jour,
    /// du profil minimal et des `id` de prises Watch déjà enregistrées (acquittées).
    private func snapshotWatch() -> WatchSyncSnapshot {
        let profil = profilCourant()
        // Aussi loin qu'une prise peut arriver en retard : bornés au jour, les acquittements
        // oubliaient une prise d'avant minuit reçue après, que la montre renvoyait sans fin.
        let limite = Date.now.addingTimeInterval(-PriseWatch.retardLivraisonMax)
        let desc = FetchDescriptor<HydrationLog>(
            predicate: #Predicate { $0.loggedAt >= limite && $0.watchUUID != nil })
        let acquittés = ((try? modelContext.fetch(desc)) ?? []).compactMap(\.watchUUID)
        return WatchSyncSnapshot(
            objectifML: breakdown?.totalML ?? 0,
            consomméML: consomméAujourdhui,
            quickAdds: profil.quickAdds,
            configuré: breakdown != nil,
            sexeRaw: profil.sexe?.rawValue,
            etatPhysioRaw: profil.etatPhysio == .aucun ? nil : profil.etatPhysio.rawValue,
            renalBonusML: profil.renalBonusEffectifML,
            activitySensitivity: profil.activitySensitivity,
            weatherSensitivity: profil.weatherSensitivity,
            manualAdjustmentML: profil.manualAdjustmentML,
            acquittés: acquittés,
            générémLe: .now,
            bodyWeightKg: profil.poidsPourCalcul,
            themeRaw: WelloTheme.current.rawValue,
            supprimées: Array(prisesWatchSupprimées))
    }

    /// Pousse l'état courant vers la Watch (après toute mutation, et à l'activation de la session :
    /// un envoi tenté avant est perdu).
    func pousserSnapshotWatch() {
        pousser(snapshotWatch())
    }

    /// Épargne à la montre un réveil quand son mirroir du jour est déjà le bon.
    private func pousserSnapshotWatchSiChangé() {
        let snapshot = snapshotWatch()
        guard montrePubliée.map({ snapshot.apporteDuNouveau(depuis: $0) }) ?? true else { return }
        pousser(snapshot)
    }

    private func pousser(_ snapshot: WatchSyncSnapshot) {
        // Refusé (session inactive, app absente de la montre) : à retenter au prochain passage.
        montrePubliée = watchSync.pousser(snapshot) ? snapshot : nil
    }

    /// Actualise la Live Activity du jour avec le consommé/objectif courants (démarre au besoin).
    private func rafraîchirLiveActivité() {
        liveActivity.mettreÀJour(consomméML: consomméAujourdhui, objectifML: breakdown?.totalML ?? 0)
    }

    /// Enregistre une prise reçue de la Watch (déduplication par `watchUUID`). Écrit l'eau dans
    /// Santé.app (l'iPhone reste l'unique écrivain HealthKit), replanifie les rappels, recharge
    /// widgets + Watch (avec l'`id` désormais acquitté).
    func enregistrerPriseDistante(_ prise: PriseWatch) async {
        let id = prise.id
        let déjàVue = FetchDescriptor<HydrationLog>(predicate: #Predicate { $0.watchUUID == id })
        if let existe = try? modelContext.fetch(déjàVue), !existe.isEmpty {
            pousserSnapshotWatch()   // déjà enregistrée : re-acquitter suffit
            return
        }
        // Supprimée entre-temps (poignet ou iPhone) : la double livraison ne doit pas la ressusciter.
        guard !prisesWatchSupprimées.contains(id) else {
            pousserSnapshotWatch()   // la montre l'ignore encore : sans cela, elle la renverrait sans fin
            return
        }
        let entrée = HydrationLog(amountML: prise.amountML, loggedAt: prise.loggedAt, source: "watch",
                                  drinkType: "water", coefficient: 1.0, watchUUID: id)
        modelContext.insert(entrée)
        amorcerJour()
        // La prise porte l'heure du poignet : elle peut tomber la veille (synchro juste après
        // minuit), auquel cas c'est le `DailyGoal` d'hier qu'il faut resynchroniser.
        propagerChangement(jourTouché: prise.loggedAt)
        await écrireDansSanté(entrée)
        if let objectif = breakdown?.totalML {
            await planifierSelonPalier(objectifML: objectif)
        }
    }

    /// Annulation au poignet. Retenue même si la prise n'est pas encore arrivée : les deux canaux
    /// WatchConnectivity ne garantissent pas l'ordre.
    func annulerPriseDistante(_ annulation: AnnulationWatch) async {
        let id = annulation.id
        marquerSupprimée(id)
        let desc = FetchDescriptor<HydrationLog>(predicate: #Predicate { $0.watchUUID == id })
        guard let prise = try? modelContext.fetch(desc).first else { return }
        await supprimer(prise)
    }

    private var prisesWatchSupprimées: Set<UUID> {
        let brutes = (défauts.dictionary(forKey: Clés.prisesWatchSupprimées) as? [String: Double]) ?? [:]
        return PierresTombales.valides(brutes, maintenant: .now, ttl: PriseWatch.retardLivraisonMax)
    }

    private func marquerSupprimée(_ id: UUID) {
        let brutes = (défauts.dictionary(forKey: Clés.prisesWatchSupprimées) as? [String: Double]) ?? [:]
        défauts.set(PierresTombales.enAjoutant(id, à: brutes, maintenant: .now, ttl: PriseWatch.retardLivraisonMax),
                    forKey: Clés.prisesWatchSupprimées)
    }

    /// Reconstruit le `GoalBreakdown` du jour à partir du `DailyGoal` persisté, s'il existe.
    /// Sert à amorcer l'affichage au démarrage à froid avant le recalcul asynchrone. Le plafond
    /// de sécurité est déduit (total bridé sous le besoin physiologique).
    private func objectifDuJourPersisté() -> GoalBreakdown? {
        let jour = Calendar.current.startOfDay(for: .now)
        let descripteur = FetchDescriptor<DailyGoal>(predicate: #Predicate { $0.date == jour })
        guard let g = try? modelContext.fetch(descripteur).first else { return nil }
        let physiologique = g.baseML + g.activityBonusML + g.weatherBonusML + g.altitudeBonusML
            + g.lifeStageBonusML + g.renalBonusML + g.bodyBonusML + g.manualAdjustmentML
        return GoalBreakdown(baseML: g.baseML, activityBonusML: g.activityBonusML,
                             weatherBonusML: g.weatherBonusML, altitudeBonusML: g.altitudeBonusML,
                             lifeStageBonusML: g.lifeStageBonusML, renalBonusML: g.renalBonusML,
                             bodyBonusML: g.bodyBonusML, manualAdjustmentML: g.manualAdjustmentML,
                             totalML: g.totalML, plafondAppliqué: g.totalML < physiologique)
    }

    private func upsertDailyGoal(_ r: GoalBreakdown) {
        let jour = Calendar.current.startOfDay(for: .now)
        let descripteur = FetchDescriptor<DailyGoal>(predicate: #Predicate { $0.date == jour })

        if let goal = try? modelContext.fetch(descripteur).first {
            goal.baseML = r.baseML
            goal.activityBonusML = r.activityBonusML
            goal.weatherBonusML = r.weatherBonusML
            goal.altitudeBonusML = r.altitudeBonusML
            goal.lifeStageBonusML = r.lifeStageBonusML
            goal.renalBonusML = r.renalBonusML
            goal.bodyBonusML = r.bodyBonusML
            goal.manualAdjustmentML = r.manualAdjustmentML
            goal.totalML = r.totalML
            goal.calculatedAt = .now
        } else {
            let goal = DailyGoal(date: jour, baseML: r.baseML, activityBonusML: r.activityBonusML,
                                 weatherBonusML: r.weatherBonusML, altitudeBonusML: r.altitudeBonusML,
                                 lifeStageBonusML: r.lifeStageBonusML, renalBonusML: r.renalBonusML,
                                 bodyBonusML: r.bodyBonusML, manualAdjustmentML: r.manualAdjustmentML,
                                 totalML: r.totalML)
            modelContext.insert(goal)
        }
    }
}
