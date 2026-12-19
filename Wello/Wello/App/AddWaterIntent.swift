import AppIntents
import SwiftData
import WidgetKit
import WelloKit

/// Ajoute une prise d'eau sans ouvrir l'app. Intent **partagé** (dossier `App/`, membre des cibles
/// app ET widget) : utilisé par le widget moyen (boutons +150/+250/+500), le Control Widget iOS 18,
/// et les App Shortcuts (Siri / Spotlight / Bouton Action) déclarés dans `WaterAppShortcuts`.
///
/// `LiveActivityIntent` : iOS exécute alors l'intent dans le process de **l'app** (réveillée sans
/// s'afficher), et non dans l'extension. La prise suit donc le chemin normal : rappels, Live Activity,
/// Santé et montre sont à jour aussitôt, au lieu d'attendre la prochaine ouverture.
struct AddWaterIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Ajouter de l'eau"
    static var description = IntentDescription("Enregistre une prise d'eau dans Wello.")
    /// Logging en tâche de fond : ni le Bouton Action ni Siri n'ouvrent l'app.
    static var openAppWhenRun = false

    @Parameter(title: "Quantité (ml)", default: 250, inclusiveRange: (10, 3000))
    var amountML: Int

    init() {}
    init(amountML: Int) { self.amountML = amountML }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let total = try await PriseExterne.enregistrer(ml: amountML)
        return .result(dialog: PriseExterne.confirmation(ml: amountML, total: total))
    }
}

/// Enregistrement d'une prise demandée hors de l'interface de l'app (widget, Siri, contrôle).
@MainActor
enum PriseExterne {
    /// Chemin complet, branché par l'app à son lancement ; `nil` dans l'extension widget.
    /// Renvoie le total du jour (ml).
    static var relais: ((Int) async throws -> Int)?

    static func enregistrer(ml: Int) async throws -> Int {
        // Base momentanément inaccessible : échouer franchement plutôt que d'annoncer une prise perdue.
        guard WelloShared.estPersistant else { throw CocoaError(.fileReadNoPermission) }
        if let relais { return try await relais(ml) }
        return try enregistrerDansLaBase(ml: ml)
    }

    /// Repli si l'intent s'exécute malgré tout dans l'extension : la prise est écrite dans la base
    /// partagée, et l'app fera le reste (Santé, rappels, Live Activity) à son réveil suivant.
    private static func enregistrerDansLaBase(ml: Int) throws -> Int {
        let ctx = ModelContext(WelloShared.partagé)
        // L'extension n'a pas accès à Santé : la source « widget » signale à l'app de l'y écrire.
        ctx.insert(HydrationLog(amountML: ml, source: "widget", drinkType: "water", coefficient: 1.0))
        try ctx.save()

        let début = Calendar.current.startOfDay(for: .now)
        let descripteur = FetchDescriptor<HydrationLog>(predicate: #Predicate { $0.loggedAt >= début })
        let total = clampedDayTotal((try? ctx.fetch(descripteur))?.reduce(0) { $0 + $1.effectiveML } ?? ml)

        // Le `DailyGoal` du jour porte son consommé (colonne dénormalisée que lisent l'historique
        // et les analyses) : ce code écrit hors de l'app, c'est à lui de la maintenir — sinon
        // l'historique afficherait un « bu » d'avant la prise jusqu'au prochain recalcul complet.
        let jour = FetchDescriptor<DailyGoal>(predicate: #Predicate { $0.date == début })
        if let goal = try? ctx.fetch(jour).first {
            goal.consumedML = total
        } else if let provisoire = DailyGoal.provisoire(pour: début, dans: ctx) {
            // App pas encore ouverte aujourd'hui : sans objectif, ce jour manquerait à l'historique.
            provisoire.consumedML = total
            ctx.insert(provisoire)
        }
        try? ctx.save()
        WidgetCenter.shared.reloadAllTimelines()
        return total
    }

    /// Retour utile pour Siri (« 250 ml ajoutés, tu en es à 1,2 L »).
    static func confirmation(ml: Int, total: Int) -> IntentDialog {
        let litres = Double(total) / 1000
        return "\(ml) ml ajoutés — tu en es à \(litres.formatted(.number.precision(.fractionLength(1)))) L aujourd'hui. 💧"
    }
}
