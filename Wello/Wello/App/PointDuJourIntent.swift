import AppIntents
import Foundation
import WelloKit

/// « Où j'en suis dans Wello ? » : ce qui est bu, l'objectif et le prochain verre, sans ouvrir l'app.
struct PointDuJourIntent: AppIntent {
    static var title: LocalizedStringResource = "Où j'en suis"
    static var description = IntentDescription("Dit ce que tu as bu aujourd'hui, ton objectif et le prochain verre.")
    static var openAppWhenRun = false

    /// Branché par l'app à son lancement. L'intent s'exécute dans son process.
    @MainActor static var relais: (() -> PointDuJour?)?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Base momentanément inaccessible : échouer plutôt que d'annoncer « 0 L ».
        guard let relais = Self.relais else { throw CocoaError(.fileReadNoPermission) }
        return .result(dialog: IntentDialog(Self.réponse(relais())))
    }

    static func réponse(_ point: PointDuJour?) -> LocalizedStringResource {
        guard let point else { return "Ouvre Wello pour calculer ton objectif." }
        let bu = litres(point.consomméML), objectif = litres(point.objectifML)
        if point.consomméML >= point.objectifML { return "Objectif atteint : \(bu) L bus sur \(objectif) L." }
        guard let prochaine = point.prochaine else {
            return "Tu as bu \(bu) L sur \(objectif) L. Inutile de forcer ce soir."
        }
        if point.pourMaintenant { return "Tu as bu \(bu) L sur \(objectif) L. Bois \(prochaine.ml) ml maintenant." }
        let heure = prochaine.date.formatted(date: .omitted, time: .shortened)
        return "Tu as bu \(bu) L sur \(objectif) L. Prochain verre à \(heure) : \(prochaine.ml) ml."
    }

    /// Deux décimales : arrondi au dixième, 1,96 L sur 2 L se lirait « 2 L sur 2 L ».
    private static func litres(_ ml: Int) -> String {
        (Double(ml) / 1000).formatted(.number.precision(.fractionLength(0...2)).rounded(rule: .down))
    }
}
