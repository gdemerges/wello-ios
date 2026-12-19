import Foundation

/// Heures admises pour une prise saisie ou corrigée après coup. Pur → testable via `swift test`.
public enum HeurePrise {
    /// Heures saisissables pour `jour` : la journée entière si elle est révolue, jusqu'à maintenant
    /// sinon (on ne note pas un verre à venir).
    public static func plage(jour: Date, maintenant: Date,
                             calendar: Calendar = .current) -> ClosedRange<Date> {
        let début = calendar.startOfDay(for: jour)
        let finDeJournée = (calendar.date(byAdding: .day, value: 1, to: début) ?? début)
            .addingTimeInterval(-1)
        return début...max(début, min(finDeJournée, maintenant))
    }

    /// Heure proposée à l'ouverture de la saisie : maintenant pour aujourd'hui, midi pour un jour
    /// passé (repère neutre, à ajuster).
    public static func parDéfaut(jour: Date, maintenant: Date,
                                 calendar: Calendar = .current) -> Date {
        if calendar.isDate(jour, inSameDayAs: maintenant) { return maintenant }
        let début = calendar.startOfDay(for: jour)
        return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: début) ?? début
    }
}
