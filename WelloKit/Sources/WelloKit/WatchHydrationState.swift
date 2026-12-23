import Foundation

/// État d'affichage de l'app Watch, dérivé **purement** d'un snapshot autoritaire (iPhone) et
/// d'une file de prises locales optimistes. Cœur de la réconciliation sans double comptage :
/// `consommé = snapshot.consomméML + Σ prises locales non acquittées`. Pur et testable en CLI.
public struct ÉtatHydratationWatch: Sendable, Equatable {
    /// Dernier mirroir reçu de l'iPhone. `nil` tant que la Watch n'a jamais synchronisé.
    public private(set) var snapshot: WatchSyncSnapshot?
    /// Prises saisies au poignet, persistées jusqu'à acquittement par l'iPhone.
    public private(set) var prisesLocales: [PriseWatch]
    /// Dernière énergie active lue sur la Watch (kcal), pour le recalcul autonome de l'objectif.
    public private(set) var énergieActiveKcal: Double
    /// Prises saisies au poignet qu'on peut encore annuler, acquittées ou non.
    private var annulables: [PriseWatch]
    /// Prises annulées : retranchées tant que l'iPhone les compte encore.
    private var annulées: [PriseWatch] = []

    public init(snapshot: WatchSyncSnapshot? = nil,
                prisesLocales: [PriseWatch] = [],
                énergieActiveKcal: Double = 0) {
        self.snapshot = snapshot
        self.prisesLocales = prisesLocales
        self.annulables = prisesLocales
        self.énergieActiveKcal = énergieActiveKcal
    }

    /// Vrai dès que l'iPhone a fourni un objectif configuré.
    public var configuré: Bool { snapshot?.configuré ?? false }

    /// Montants des 3 boutons d'ajout rapide (repli sur les défauts).
    public var quickAdds: [Int] { snapshot?.quickAdds ?? [150, 250, 500] }

    /// Prises pas encore absorbées par l'iPhone (id ∉ acquittés du snapshot).
    public var prisesEnAttente: [PriseWatch] {
        let acquittés = Set(snapshot?.acquittés ?? [])
        return prisesLocales.filter { !acquittés.contains($0.id) }
    }

    public var consomméML: Int { consomméML(le: .now) }

    /// Consommé affiché : total autoritaire + prises optimistes non acquittées − prises annulées que
    /// l'iPhone compte encore. Seul le jour demandé compte : un mirroir d'hier n'apporte plus rien.
    public func consomméML(le maintenant: Date, calendar: Calendar = .current) -> Int {
        func duJour(_ p: PriseWatch) -> Bool { calendar.isDate(p.loggedAt, inSameDayAs: maintenant) }
        let acquittés = Set(snapshot?.acquittés ?? [])
        let autoritaire = estÀJour(le: maintenant, calendar: calendar) ? (snapshot?.consomméML ?? 0) : 0
        let enAttente = prisesEnAttente.filter(duJour).reduce(0) { $0 + $1.amountML }
        let retirées = annulées.filter { duJour($0) && acquittés.contains($0.id) }.reduce(0) { $0 + $1.amountML }
        return max(0, autoritaire + enAttente - retirées)
    }

    private func estÀJour(le maintenant: Date, calendar: Calendar = .current) -> Bool {
        snapshot.map { calendar.isDate($0.générémLe, inSameDayAs: maintenant) } ?? false
    }

    public var objectifML: Int { objectifML(le: .now) }

    /// Objectif affiché : `max(poussé, recalculé)`. La météo reste portée par le poussé (iPhone) ;
    /// la part « activité » peut monter au poignet via les séances locales. Un objectif poussé hier
    /// porte les bonus d'hier : on s'en tient alors au recalcul. 0 si non configuré.
    public func objectifML(le maintenant: Date, calendar: Calendar = .current) -> Int {
        guard let s = snapshot, s.configuré else { return 0 }
        guard let recalculé = objectifRecalculé(s) else { return s.objectifML }
        return estÀJour(le: maintenant, calendar: calendar) ? max(s.objectifML, recalculé) : recalculé
    }

    /// Vrai s'il reste une prise du jour, saisie au poignet, à annuler.
    public var peutAnnuler: Bool { annulables.contains { Calendar.current.isDateInToday($0.loggedAt) } }

    /// Affichage de progression (anneau/%/libellés), réutilise le type widget.
    public var progress: WidgetProgress {
        WidgetProgress(consomméML: consomméML, objectifML: objectifML)
    }

    // MARK: Mutations

    /// Ajoute une prise locale (affichage optimiste immédiat).
    public mutating func ajouterPrise(_ prise: PriseWatch) {
        prisesLocales.append(prise)
        annulables.append(prise)
    }

    /// Applique un snapshot reçu de l'iPhone et purge les prises locales désormais acquittées.
    public mutating func appliquer(_ s: WatchSyncSnapshot) {
        snapshot = s
        let acquittés = Set(s.acquittés)
        let supprimées = Set(s.supprimées)
        prisesLocales.removeAll { acquittés.contains($0.id) || supprimées.contains($0.id) }
        annulables.removeAll { supprimées.contains($0.id) }
        annulées.removeAll { !Calendar.current.isDateInToday($0.loggedAt) }
    }

    /// Met à jour l'énergie active (kcal) lue sur la Watch.
    public mutating func mettreÀJourÉnergie(_ kcal: Double) {
        énergieActiveKcal = kcal
    }

    /// Annule la dernière prise du jour saisie au poignet, **même déjà transmise** : l'acquittement
    /// arrive en une seconde, n'annuler que les prises en attente rendait le bouton inopérant. À
    /// l'appelant de prévenir l'iPhone (`AnnulationWatch`). `nil` s'il n'y a rien à annuler.
    @discardableResult
    public mutating func annulerDernière() -> PriseWatch? {
        guard let i = annulables.lastIndex(where: { Calendar.current.isDateInToday($0.loggedAt) }) else { return nil }
        let prise = annulables.remove(at: i)
        prisesLocales.removeAll { $0.id == prise.id }
        annulées.append(prise)
        return prise
    }

    // MARK: Recalcul

    /// Objectif recalculé au poignet depuis le profil du snapshot + l'énergie active locale.
    /// `nil` si le sexe est inconnu (on ne fabrique pas de base sans lui).
    private func objectifRecalculé(_ s: WatchSyncSnapshot) -> Int? {
        guard let sexeRaw = s.sexeRaw, let sexe = BiologicalSex(rawValue: sexeRaw) else { return nil }
        let inputs = CalculatorInputs(
            sex: sexe,
            activeEnergyKcal: énergieActiveKcal,
            weather: nil,   // la météo reste portée par l'objectif poussé
            physiologicalState: s.etatPhysioRaw.flatMap(PhysiologicalState.init(rawValue:)) ?? .aucun,
            renalBonusML: s.renalBonusML,
            bodyWeightKg: s.bodyWeightKg,
            tuning: CalculatorTuning(activityMultiplier: s.activitySensitivity,
                                     weatherMultiplier: s.weatherSensitivity,
                                     manualAdjustmentML: s.manualAdjustmentML))
        return HydrationCalculator().calculate(inputs).totalML
    }
}
