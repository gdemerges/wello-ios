import AppIntents

/// Contenances citables à Siri. Une phrase de raccourci n'accepte qu'un choix fermé, pas un nombre
/// libre : celui-ci passe par `AjouterQuantitéIntent`, qui le demande ensuite.
enum ContenanceEau: String, AppEnum {
    case petitVerre, verre, grandVerre, gourde, bouteille

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Contenance" }
    static var caseDisplayRepresentations: [ContenanceEau: DisplayRepresentation] {
        [.petitVerre: DisplayRepresentation(title: "un petit verre", subtitle: "150 ml"),
         .verre: DisplayRepresentation(title: "un verre", subtitle: "250 ml"),
         .grandVerre: DisplayRepresentation(title: "un grand verre", subtitle: "330 ml"),
         .gourde: DisplayRepresentation(title: "une gourde", subtitle: "500 ml"),
         .bouteille: DisplayRepresentation(title: "une grande bouteille", subtitle: "1000 ml")]
    }

    var ml: Int {
        switch self {
        case .petitVerre: 150
        case .verre: 250
        case .grandVerre: 330
        case .gourde: 500
        case .bouteille: 1000
        }
    }
}

/// « Ajoute une gourde à Wello ».
struct AjouterContenanceIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Ajouter un verre ou une gourde"
    static var description = IntentDescription("Enregistre une prise d'eau dans Wello.")
    static var openAppWhenRun = false

    @Parameter(title: "Contenance")
    var contenance: ContenanceEau

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let total = try await PriseExterne.enregistrer(ml: contenance.ml)
        return .result(dialog: PriseExterne.confirmation(ml: contenance.ml, total: total))
    }
}

/// « Ajoute une quantité à Wello » : Siri demande combien.
struct AjouterQuantitéIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Ajouter une quantité précise"
    static var description = IntentDescription("Enregistre une prise d'eau dans Wello.")
    static var openAppWhenRun = false

    @Parameter(title: "Quantité (ml)", inclusiveRange: (10, 3000),
               requestValueDialog: "Combien de millilitres ?")
    var quantité: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let total = try await PriseExterne.enregistrer(ml: quantité)
        return .result(dialog: PriseExterne.confirmation(ml: quantité, total: total))
    }
}
