import Foundation
import os
import UserNotifications
import WelloKit

/// Planifie les rappels d'hydratation : dans la journée d'éveil (7h–21h sans réglage), jamais deux rapprochés,
/// rappel post-séance, et rappels fixes (14h et 17h par défaut), posés pour le jour même et la semaine à venir. Action directe « logger 250 ml ».
///
/// `@unchecked Sendable` : `UNUserNotificationCenter` est un singleton thread-safe.
final class NotificationService: NotificationServicing, @unchecked Sendable {

    static let actionLog250 = "WELLO_LOG_250"
    static let actionSnooze = "WELLO_SNOOZE"
    static let catégorieRappel = "WELLO_RAPPEL"
    private static func id(jour: Int, rang: Int) -> String { "wello.rappel.\(jour).\(rang)" }
    private static let idsDuJour = (0..<AdaptiveReminderPlanner.plafondParJour).map { id(jour: 0, rang: $0) }
    /// Tous les identifiants de rappels planifiables (J à J+horizon), plus ceux des versions
    /// précédentes : la purge reste synchrone et ne touche ni au bilan ni au snooze.
    private static let idsRappels: [String] = {
        let rangs = 0..<AdaptiveReminderPlanner.plafondParJour
        let actuels = (0...RappelsÀVenir.horizonJours).flatMap { j in rangs.map { id(jour: j, rang: $0) } }
        return actuels + ["wello.14h", "wello.17h"] + rangs.map { "wello.adaptif.\($0)" }
    }()

    private let center = UNUserNotificationCenter.current()
    private let rédacteur = RappelRédacteur()

    /// Rappels des jours suivants déjà posés par ce process : ils ne dépendent pas du
    /// consommé, et chaque verre en reposait sinon une cinquantaine à l'identique. Oublié dès qu'un
    /// ajout échoue ou que tout est annulé.
    private let joursSuivantsPosés = OSAllocatedUnfairLock<[[Date]]?>(initialState: nil)

    init() {
        let logger = UNNotificationAction(identifier: Self.actionLog250,
                                          title: String(localized: "Logger 250 ml"), options: [])
        let snooze = UNNotificationAction(identifier: Self.actionSnooze,
                                          title: String(localized: "Plus tard (1h)"), options: [])
        let catégorie = UNNotificationCategory(identifier: Self.catégorieRappel,
                                               actions: [logger, snooze], intentIdentifiers: [])
        center.setNotificationCategories([catégorie])
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func autorisationAccordée() async -> Bool {
        let réglages = await center.notificationSettings()
        let accordée = réglages.authorizationStatus == .authorized || réglages.authorizationStatus == .provisional
        if !accordée { oublierJoursSuivants() }
        return accordée
    }

    func planifierRappels(objectifML: Int, consomméML: Int, muetAujourdhui: Bool, fenêtre: FenêtreÉveil) async {
        let minutes = RappelsFixes.minutes(fenêtre)
        let début = Calendar.current.startOfDay(for: .now)
        let heures = minutes.compactMap {
            Calendar.current.date(bySettingHour: $0 / 60, minute: $0 % 60, second: 0, of: début)
        }
        planifier(aujourdhui: muetAujourdhui ? [] : heures.filter { $0 > .now },
                  minutesSuivantes: minutes, objectifML: objectifML,
                  consomméML: consomméML, fenêtre: fenêtre)
    }

    func planifierRappelsAdaptatifs(auxHeures heures: [Date], minutesSuivantes: [Int], objectifML: Int,
                                    consomméML: Int, fenêtre: FenêtreÉveil) async {
        // Sans trou habituel à combler, les jours suivants gardent au moins les rappels fixes.
        planifier(aujourdhui: heures,
                  minutesSuivantes: minutesSuivantes.isEmpty ? RappelsFixes.minutes(fenêtre) : minutesSuivantes,
                  objectifML: objectifML, consomméML: consomméML, fenêtre: fenêtre)
    }

    /// Repart d'une ardoise propre (recalcul à chaque prise/refresh), puis pose les rappels du jour
    /// — contextualisés, et aucun si l'objectif est atteint — et ceux des jours suivants, dont le
    /// texte reste générique : on ne sait pas encore ce qui aura été bu.
    private func planifier(aujourdhui: [Date], minutesSuivantes: [Int], objectifML: Int,
                           consomméML: Int, fenêtre: FenêtreÉveil) {
        let suivants = RappelsÀVenir.dates(minutes: minutesSuivantes, après: .now)
        let reposerSuivants = joursSuivantsPosés.withLock { posés in
            defer { posés = suivants }
            return posés != suivants
        }
        center.removePendingNotificationRequests(withIdentifiers: reposerSuivants ? Self.idsRappels : Self.idsDuJour)
        let cal = Calendar.current
        if consomméML < objectifML {
            for (rang, date) in aujourdhui.prefix(AdaptiveReminderPlanner.plafondParJour).enumerated() {
                let c = cal.dateComponents([.hour, .minute], from: date)
                let message = rédacteur.message(heureRappelMin: (c.hour ?? 0) * 60 + (c.minute ?? 0),
                                                objectifML: objectifML, consomméML: consomméML,
                                                fenêtre: fenêtre)
                ajouterRappel(corps(message), le: date, id: Self.id(jour: 0, rang: rang))
            }
        }
        guard reposerSuivants else { return }
        let générique = String(localized: "Petit rappel : pense à boire 💧")
        for (j, dates) in suivants.enumerated() {
            for (rang, date) in dates.prefix(AdaptiveReminderPlanner.plafondParJour).enumerated() {
                ajouterRappel(générique, le: date, id: Self.id(jour: j + 1, rang: rang))
            }
        }
    }

    /// Sans `await` : jusqu'à une cinquantaine de requêtes par prise, inutile d'attendre chacune.
    private func ajouterRappel(_ corps: String, le date: Date, id: String) {
        let contenu = UNMutableNotificationContent()
        contenu.title = String(localized: "Hydratation")
        contenu.body = corps
        contenu.categoryIdentifier = Self.catégorieRappel
        contenu.sound = .default
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: contenu, trigger: trigger)) { [weak self] erreur in
            if erreur != nil { self?.oublierJoursSuivants() }
        }
    }

    /// Traduit un `MessageRappel` (sémantique, WelloKit) en corps de notification localisé.
    /// Clés stables + `%lld` (convention du catalogue) plutôt qu'une clé interpolée.
    private func corps(_ message: MessageRappel) -> String {
        let clé: String
        switch message.ton {
        case .enAvance:     clé = "rappel.enAvance"
        case .dansLesTemps: clé = "rappel.dansLesTemps"
        case .enRetard:     clé = "rappel.enRetard"
        case .grosRetard:   clé = "rappel.grosRetard"
        }
        return String(format: NSLocalizedString(clé, comment: "Corps de rappel d'hydratation"),
                      message.restantML)
    }

    func programmerBilanHebdomadaire() async {
        // Récurrent chaque dimanche 19h. Sans catégorie : la notif ouvre l'app (pas d'action +250).
        // Même identifiant : l'ajout remplace la requête en attente, rien à retirer avant.
        let contenu = UNMutableNotificationContent()
        contenu.title = String(localized: "Ton bilan de la semaine")
        contenu.body = String(localized: "Jours atteints, moyenne, tendance — jette un œil 📊")
        contenu.sound = .default

        var comps = DateComponents()
        comps.weekday = 1   // dimanche (1 = dimanche dans le calendrier grégorien)
        comps.hour = 19
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        let req = UNNotificationRequest(identifier: "wello.bilanhebdo", content: contenu, trigger: trigger)
        try? await center.add(req)
    }

    func programmerBriefings(_ briefings: [BriefingProgrammé]) async {
        let ids = (0...HydrationStore.joursBriefing).map { "wello.briefing.\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        for (id, briefing) in zip(ids, briefings) {
            let contenu = UNMutableNotificationContent()
            contenu.title = String(localized: "Ta journée")
            contenu.body = briefing.corps
            contenu.sound = .default
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: briefing.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: id, content: contenu, trigger: trigger))
        }
    }

    func programmerRappelPostSéance() async {
        let contenu = UNMutableNotificationContent()
        contenu.title = String(localized: "Bien joué pour ta séance 💪")
        contenu.body = String(localized: "Bois ~500 ml dans l'heure pour récupérer.")
        contenu.categoryIdentifier = Self.catégorieRappel
        contenu.sound = .default

        // On évite de superposer aux rappels horaires (jamais deux rapprochés).
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: RappelPostSéance.délai, repeats: false)
        let req = UNNotificationRequest(identifier: "wello.postseance", content: contenu, trigger: trigger)
        try? await center.add(req)
    }

    func programmerSnooze() async {
        let contenu = UNMutableNotificationContent()
        contenu.title = String(localized: "Hydratation")
        contenu.body = String(localized: "Petit rappel : pense à boire 💧")
        contenu.categoryIdentifier = Self.catégorieRappel
        contenu.sound = .default

        // Reprogrammé dans 1h (action « Plus tard »).
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 60 * 60, repeats: false)
        let req = UNNotificationRequest(identifier: "wello.snooze", content: contenu, trigger: trigger)
        try? await center.add(req)
    }

    private func oublierJoursSuivants() {
        joursSuivantsPosés.withLock { $0 = nil }
    }

    func annulerTout() async {
        oublierJoursSuivants()
        center.removeAllPendingNotificationRequests()
    }

    func désactiverPourLaJournée() async {
        oublierJoursSuivants()
        // Annule tout (snooze et post-séance compris) ; l'appelant repose ensuite les jours suivants.
        center.removeAllPendingNotificationRequests()
    }
}
