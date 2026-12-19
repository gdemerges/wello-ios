import WidgetKit
import SwiftUI
import AppIntents

/// Réglage du contrôle, proposé par iOS quand on le modifie (appui long ▸ Modifier).
struct RéglageContrôle: ControlConfigurationIntent {
    static var title: LocalizedStringResource = "Ajouter de l'eau"
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Quantité (ml)", default: 250, inclusiveRange: (10, 3000))
    var quantité: Int
}

/// Control Widget : un bouton « + eau » posable dans le **Centre de contrôle**, sur
/// l'**écran verrouillé** ou déclenchable par le **Bouton Action**. Une pression enregistre la
/// quantité choisie (250 ml par défaut) via `AddWaterIntent` sans ouvrir l'app.
struct WelloControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "Life.Wello.control.addWater", intent: RéglageContrôle.self) { réglage in
            ControlWidgetButton(action: AddWaterIntent(amountML: réglage.quantité)) {
                Label("Ajouter \(réglage.quantité) ml", systemImage: "drop.fill")
            }
        }
        .displayName("Wello — Ajouter de l'eau")
        .description("Enregistre une prise d'eau sans ouvrir l'app.")
    }
}
