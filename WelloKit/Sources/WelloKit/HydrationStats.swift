import Foundation

/// Total d'un jour : consommé vs objectif. Brique des statistiques d'historique.
public struct DailyTotal: Sendable, Equatable {
    public let consumedML: Int
    public let goalML: Int

    public init(consumedML: Int, goalML: Int) {
        self.consumedML = consumedML
        self.goalML = goalML
    }

    /// Objectif atteint ce jour-là.
    public var reached: Bool { goalML > 0 && consumedML >= goalML }
}

/// Total d'un jour situé au calendrier : les séries ont besoin de voir les trous.
public struct DatedTotal: Sendable, Equatable {
    public let date: Date
    public let total: DailyTotal

    public init(date: Date, total: DailyTotal) {
        self.date = date
        self.total = total
    }
}

/// Progression cumulée sur une période (semaine/mois en cours) : somme du consommé vs somme des
/// objectifs individuels des jours comptés. Distinct des moyennes glissantes ci-dessous : ici
/// l'objectif suit les besoins réels jour par jour (météo, activité…), pas un total fixe.
public struct PeriodGoal: Sendable, Equatable {
    public let consumedML: Int
    public let goalML: Int
    public let daysCounted: Int

    public init(consumedML: Int, goalML: Int, daysCounted: Int) {
        self.consumedML = consumedML
        self.goalML = goalML
        self.daysCounted = daysCounted
    }

    /// 0…1, plafonné même si le consommé dépasse l'objectif cumulé (la barre ne déborde pas).
    public var progress: Double {
        guard goalML > 0 else { return 0 }
        return min(1, Double(consumedML) / Double(goalML))
    }
}

/// Statistiques d'hydratation dérivées d'une suite de jours. Fonctions pures, testables.
public enum HydrationStats {

    /// Série en cours : jours **calendaires** consécutifs ayant atteint l'objectif. Un « aujourd'hui »
    /// encore en cours ne la casse pas ; un jour sans donnée, si. `jours` du plus récent au plus ancien.
    public static func currentStreak(_ jours: [DatedTotal], aujourdhui: Date,
                                     calendar: Calendar = .current) -> Int {
        var n = 0
        var attendu = calendar.startOfDay(for: aujourdhui)
        func reculer() { attendu = calendar.date(byAdding: .day, value: -1, to: attendu) ?? .distantPast }
        // Aujourd'hui absent ou pas encore atteint : la série s'évalue depuis hier.
        if jours.first(where: { calendar.isDate($0.date, inSameDayAs: attendu) })?.total.reached != true { reculer() }
        for j in jours where calendar.startOfDay(for: j.date) <= attendu {
            guard calendar.isDate(j.date, inSameDayAs: attendu), j.total.reached else { break }
            n += 1
            reculer()
        }
        return n
    }

    /// Totaux à retenir pour les moyennes et les taux : la journée en cours n'y entre qu'une fois
    /// l'objectif atteint, sinon tout paraît en baisse chaque matin. Seul jour connu, il est gardé.
    public static func joursRévolus(_ jours: [DatedTotal], aujourdhui: Date,
                                    calendar: Calendar = .current) -> [DailyTotal] {
        let révolus = jours.filter { $0.total.reached || !calendar.isDate($0.date, inSameDayAs: aujourdhui) }
        return (révolus.isEmpty ? jours : révolus).map(\.total)
    }

    /// Moyenne du consommé (ml) sur les `lastN` jours les plus récents.
    /// `days` ordonné du plus récent au plus ancien. 0 si vide.
    public static func averageConsumed(_ days: [DailyTotal], lastN: Int) -> Int {
        let échantillon = Array(days.prefix(max(0, lastN)))
        guard !échantillon.isEmpty else { return 0 }
        return échantillon.reduce(0) { $0 + $1.consumedML } / échantillon.count
    }

    /// Fraction de jours ayant atteint l'objectif (0…1). 0 si la liste est vide.
    /// L'appelant passe la fenêtre voulue, ex. `Array(days.prefix(7))`.
    public static func reachRate(_ days: [DailyTotal]) -> Double {
        guard !days.isEmpty else { return 0 }
        let atteints = days.filter(\.reached).count
        return Double(atteints) / Double(days.count)
    }

    /// Plus longue série de jours calendaires consécutifs atteints. `jours` trié par date, dans un
    /// sens ou dans l'autre ; un jour sans donnée interrompt la série.
    public static func bestStreak(_ jours: [DatedTotal], calendar: Calendar = .current) -> Int {
        var record = 0
        var courant = 0
        var précédent: Date?
        for j in jours {
            let jour = calendar.startOfDay(for: j.date)
            let contigu = précédent.map {
                abs(calendar.dateComponents([.day], from: $0, to: jour).day ?? 0) == 1
            } ?? false
            courant = j.total.reached ? (contigu ? courant + 1 : 1) : 0
            record = max(record, courant)
            précédent = jour
        }
        return record
    }

    /// Progression cumulée d'une période (`days` = jours de cette période uniquement, filtrés par
    /// l'appelant — date au calendrier hors du périmètre pur de WelloKit). Vide → `PeriodGoal` nulle.
    public static func periodGoal(_ days: [DailyTotal]) -> PeriodGoal {
        PeriodGoal(consumedML: days.reduce(0) { $0 + $1.consumedML },
                   goalML: days.reduce(0) { $0 + $1.goalML },
                   daysCounted: days.count)
    }

    /// Jour de la semaine nettement sous les autres (`weekday` : 1 = dimanche), avec son taux moyen
    /// d'atteinte et celui de l'ensemble. `nil` sans au moins 3 occurrences de chaque jour comparé,
    /// ou si l'écart reste dans le bruit.
    public static func jourFaible(_ jours: [DatedTotal], calendar: Calendar = .current)
        -> (weekday: Int, taux: Double, tauxGlobal: Double)? {
        let utiles = jours.filter { $0.total.goalML > 0 }
        func moyenne(_ j: [DatedTotal]) -> Double {
            j.reduce(0) { $0 + min(1, Double(max(0, $1.total.consumedML)) / Double($1.total.goalML)) } / Double(j.count)
        }
        let parJour = Dictionary(grouping: utiles) { calendar.component(.weekday, from: $0.date) }
            .filter { $0.value.count >= 3 }
        guard parJour.count >= 5 else { return nil }
        let taux = parJour.mapValues(moyenne)
        guard let pire = taux.min(by: { ($0.value, $0.key) < ($1.value, $1.key) }) else { return nil }
        let global = moyenne(utiles)
        return global - pire.value >= 0.10 ? (pire.key, pire.value, global) : nil
    }

    /// Somme des ml par tranche de journée. Renvoie toujours les 5 tranches dans l'ordre
    /// canonique (matin→nuit), à 0 si aucune prise. `entries` = (heure 0…23, ml).
    public static func hydrationByPeriod(_ entries: [(hour: Int, ml: Int)]) -> [(period: DayPeriod, ml: Int)] {
        var sommes: [DayPeriod: Int] = [:]
        for e in entries {
            sommes[DayPeriod.from(hour: e.hour), default: 0] += e.ml
        }
        return DayPeriod.allCases.map { (period: $0, ml: sommes[$0] ?? 0) }
    }
}
