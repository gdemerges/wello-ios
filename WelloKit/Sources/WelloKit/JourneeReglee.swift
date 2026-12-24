import Foundation

public extension FenêtreÉveil {
    /// Réglages admis pour le réveil. Les compteurs repartent à minuit : une journée réglée tient
    /// entre deux minuits.
    static let réveilsRéglables = (3 * 60)...(14 * 60)
    private static let coucherMax = 23 * 60 + 55
    private static let duréeMin = 6 * 60

    /// Couchers admis pour un réveil donné.
    static func couchersRéglables(réveilMin: Int) -> ClosedRange<Int> {
        max(17 * 60, borné(réveilMin) + duréeMin)...coucherMax
    }

    /// Horaires choisis par l'utilisateur, ramenés dans les bornes.
    static func réglée(réveilMin: Int, coucherMin: Int) -> FenêtreÉveil {
        let réveil = borné(réveilMin)
        let couchers = couchersRéglables(réveilMin: réveil)
        return FenêtreÉveil(réveilMin: réveil,
                            coucherMin: min(max(coucherMin, couchers.lowerBound), couchers.upperBound))
    }

    /// Relit un couple [réveil, coucher] stocké ; `nil` s'il est malformé.
    static func réglée(_ minutes: [Int]?) -> FenêtreÉveil? {
        guard let minutes, minutes.count == 2 else { return nil }
        return réglée(réveilMin: minutes[0], coucherMin: minutes[1])
    }

    var minutes: [Int] { [réveilMin, coucherMin] }

    private static func borné(_ réveil: Int) -> Int {
        min(max(réveil, réveilsRéglables.lowerBound), réveilsRéglables.upperBound)
    }
}

/// Rappels à heures fixes : au milieu de la journée d'éveil, puis aux cinq septièmes. Soit 14 h et 17 h
/// pour la journée par défaut (7 h – 21 h).
public enum RappelsFixes {
    public static func minutes(_ fenêtre: FenêtreÉveil) -> [Int] {
        let durée = Double(fenêtre.coucherMin - fenêtre.réveilMin)
        return [1.0 / 2, 5.0 / 7].map { part in
            Int(((Double(fenêtre.réveilMin) + durée * part) / 15).rounded()) * 15
        }
    }
}
