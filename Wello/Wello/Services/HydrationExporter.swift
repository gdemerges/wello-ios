import Foundation
import WelloKit

/// Construit les fichiers CSV d'export depuis les modèles SwiftData. Réservé à Wello+
/// (gating à l'UI). La sérialisation pure et testée vit dans `WelloKit.HydrationExport`.
enum HydrationExporter {

    /// CSV détaillé (une ligne par prise, plus récente d'abord) dans un fichier temporaire.
    static func detailFile(logs: [HydrationLog]) throws -> URL {
        let rows = logs.sorted { $0.loggedAt > $1.loggedAt }.map {
            ExportLogRow(loggedAt: $0.loggedAt, drinkLabel: $0.drink.label,
                         volumeML: $0.amountML, coefficient: $0.coefficient,
                         effectiveML: $0.effectiveML, source: $0.source)
        }
        return try écrire(HydrationExport.detailCSV(rows), nom: "Wello-prises-\(jourFichier()).csv")
    }

    /// CSV résumé (une ligne par jour avec objectif, plus récent d'abord).
    /// Même consommé que l'historique : réagrégé par minuit local, il tombait à 0 après un voyage.
    static func summaryFile(goals: [DailyGoal]) throws -> URL {
        let days = goals.sorted { $0.date > $1.date }.map {
            ExportDaySummary(day: $0.date,
                             consumedML: $0.consumedML,
                             goalML: $0.totalML)
        }
        return try écrire(HydrationExport.summaryCSV(days), nom: "Wello-jours-\(jourFichier()).csv")
    }

    /// Écrit le CSV (UTF-8 avec BOM, pour les accents sous Excel) dans le dossier temporaire.
    private static func écrire(_ csv: String, nom: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(nom)
        let bom = Data([0xEF, 0xBB, 0xBF])
        try (bom + Data(csv.utf8)).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// Supprime les exports Wello de `tmp/` : ce sont des données santé, on ne les laisse pas
    /// traîner jusqu'à la purge iOS. Appelé à la fermeture de la feuille de partage (les
    /// destinataires ont déjà consommé les fichiers), et au lancement pour les restes d'un partage interrompu.
    static func nettoyer() {
        let fm = FileManager.default
        guard let fichiers = try? fm.contentsOfDirectory(at: fm.temporaryDirectory,
                                                         includingPropertiesForKeys: nil) else { return }
        for f in fichiers where f.lastPathComponent.hasPrefix("Wello-") && ["csv", "json", "pdf"].contains(f.pathExtension) {
            try? fm.removeItem(at: f)
        }
    }

    /// Jour local (et non UTC) : après minuit, le fichier porterait la date de la veille.
    static func jourFichier() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: .now)
    }
}
