import WidgetKit
import SwiftUI
import SwiftData
import WelloKit

/// Une lecture instantanée de l'hydratation du jour pour le widget.
struct WelloEntry: TimelineEntry {
    let date: Date
    let progress: WidgetProgress
    /// Montants des 3 boutons d'ajout rapide (repris du profil).
    let quickAdds: [Int]
    /// Faux tant qu'aucun `DailyGoal` n'existe (sexe non renseigné / objectif non calculé).
    let configuré: Bool
    /// Prochaine prise conseillée ; `nil` si l'objectif est atteint ou la journée finie.
    var prochaine: PriseConseillée?

    static let placeholder = WelloEntry(
        date: .now,
        progress: WidgetProgress(consomméML: 1400, objectifML: 2300),
        quickAdds: [150, 250, 500], configuré: true,
        prochaine: PriseConseillée(date: .now, ml: 250))

    static let nonConfiguré = WelloEntry(
        date: .now, progress: WidgetProgress(consomméML: 0, objectifML: 0),
        quickAdds: [150, 250, 500], configuré: false)
}

/// Lit le store partagé et fournit la timeline. Recalculée à la demande (app/intent), remise à
/// zéro à minuit par une entrée programmée, et relue toutes les heures en filet de sécurité.
struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> WelloEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (WelloEntry) -> Void) {
        completion(context.isPreview ? .placeholder : lireÉtat())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WelloEntry>) -> Void) {
        let (entry, socle) = lire()
        var entries = [entry]
        let cal = Calendar.current
        // À l'heure dite, « à 16 h 40 » devient « maintenant » sans attendre la relecture horaire.
        if let heure = entry.prochaine?.date, heure > entry.date {
            entries.append(WelloEntry(date: heure, progress: entry.progress, quickAdds: entry.quickAdds,
                                      configuré: true, prochaine: entry.prochaine))
        }
        if entry.configuré, let minuit = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: .now)) {
            entries.append(WelloEntry(date: minuit, progress: WidgetProgress(consomméML: 0, objectifML: socle),
                                      quickAdds: entry.quickAdds, configuré: true,
                                      prochaine: plan(objectif: socle, consommé: 0, quickAdds: entry.quickAdds,
                                                      dernière: nil, à: minuit).prochaine))
        }
        let prochain = cal.date(byAdding: .hour, value: 1, to: .now) ?? .now
        completion(Timeline(entries: entries, policy: .after(prochain)))
    }

    private func lireÉtat() -> WelloEntry { lire().entry }

    /// Lit l'objectif du jour et somme les prises du jour depuis le store partagé. Renvoie aussi le
    /// socle de l'objectif, pour l'entrée de minuit.
    private func lire() -> (entry: WelloEntry, socle: Int) {
        let ctx = ModelContext(WelloShared.partagé)
        let début = Calendar.current.startOfDay(for: .now)

        let logsDesc = FetchDescriptor<HydrationLog>(predicate: #Predicate { $0.loggedAt >= début })
        let logs = (try? ctx.fetch(logsDesc)) ?? []
        let consommé = clampedDayTotal(logs.reduce(0) { $0 + $1.effectiveML })

        let goalDesc = FetchDescriptor<DailyGoal>(predicate: #Predicate { $0.date == début })
        // App pas encore ouverte aujourd'hui : on affiche l'objectif provisoire (et les boutons)
        // plutôt que « Ouvre Wello » chaque matin.
        let goal = (try? ctx.fetch(goalDesc).first) ?? DailyGoal.provisoire(pour: début, dans: ctx)

        let quick = ((try? ctx.fetch(FetchDescriptor<UserProfile>()))?.first)?.quickAdds ?? [150, 250, 500]

        let entry = WelloEntry(
            date: .now,
            progress: WidgetProgress(consomméML: consommé, objectifML: goal?.totalML ?? 0),
            quickAdds: quick,
            configuré: goal != nil,
            prochaine: plan(objectif: goal?.totalML ?? 0, consommé: consommé, quickAdds: quick,
                            dernière: logs.map(\.loggedAt).max(), à: .now).prochaine)
        return (entry, goal?.socleML ?? 0)
    }

    /// Même plan que l'accueil de l'app.
    private func plan(objectif: Int, consommé: Int, quickAdds: [Int], dernière: Date?, à date: Date) -> PlanDuJour {
        PlanDuJour(objectifML: objectif, consomméML: consommé, maintenant: date, fenêtre: WelloShared.fenêtre,
                   verreML: quickAdds.dropFirst().first ?? 250, dernièrePrise: dernière)
    }
}

/// Le widget Wello : petit + moyen (accueil) et accessoires écran verrouillé
/// (circulaire, rectangulaire, en ligne).
struct WelloWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WelloWidget", provider: Provider()) { entry in
            WelloWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Hydratation")
        .description("Ta progression du jour, avec ajout rapide.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
