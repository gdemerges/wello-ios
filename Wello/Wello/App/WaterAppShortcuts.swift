import AppIntents

/// Expose l'ajout d'eau au système : **Siri** (phrases), **Spotlight** (recherche), et le
/// **Bouton Action** (iPhone 15 Pro+) qui peut être configuré sur ce raccourci en une pression.
/// `AddWaterIntent` préréglé à 250 ml reste le geste rapide, sans aucune saisie ; les deux autres
/// raccourcis prennent une contenance dite dans la phrase, ou une quantité demandée par Siri. Provider dans la cible **app** (Apple les découvre depuis l'app).
struct WaterAppShortcuts: AppShortcutsProvider {
    /// Teinte de la vignette du raccourci dans l'app Raccourcis.
    static var shortcutTileColor: ShortcutTileColor = .blue

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddWaterIntent(amountML: 250),
            phrases: [
                "Ajoute un verre d'eau à \(.applicationName)",
                "J'ai bu de l'eau dans \(.applicationName)",
                "Note une prise d'eau avec \(.applicationName)",
                "Ajoute de l'eau à \(.applicationName)"
            ],
            shortTitle: "Ajouter 250 ml",
            systemImageName: "drop.fill"
        )
        AppShortcut(
            intent: AjouterContenanceIntent(),
            phrases: [
                "Ajoute \(\.$contenance) à \(.applicationName)",
                "J'ai bu \(\.$contenance) dans \(.applicationName)"
            ],
            shortTitle: "Ajouter un verre ou une gourde",
            systemImageName: "waterbottle.fill"
        )
        AppShortcut(
            intent: AjouterQuantitéIntent(),
            phrases: [
                "Ajoute une quantité à \(.applicationName)",
                "Note une quantité d'eau avec \(.applicationName)"
            ],
            shortTitle: "Ajouter une quantité précise",
            systemImageName: "plus.circle.fill"
        )
        AppShortcut(
            intent: PointDuJourIntent(),
            phrases: [
                "Où j'en suis dans \(.applicationName)",
                "Combien d'eau j'ai bu dans \(.applicationName)"
            ],
            shortTitle: "Où j'en suis",
            systemImageName: "chart.bar.fill"
        )
    }
}
