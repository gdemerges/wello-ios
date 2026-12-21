import Foundation

/// Calcul d'affichage pour les widgets : dérive d'un couple (consommé, objectif) en ml
/// la fraction de remplissage, le pourcentage et les libellés formatés.
/// Pur et testable en CLI ; ne dépend ni de SwiftUI ni de SwiftData.
public struct WidgetProgress: Sendable, Equatable {
    /// Consommé brut du jour (peut être négatif si des boissons diurétiques sont saisies).
    public let consomméML: Int
    /// Objectif du jour (0 si non encore calculé / non configuré).
    public let objectifML: Int

    public init(consomméML: Int, objectifML: Int) {
        self.consomméML = consomméML
        self.objectifML = objectifML
    }

    /// Consommé borné à 0 (un total négatif n'a pas de sens pour l'affichage).
    private var consomméClampé: Int { max(0, consomméML) }

    /// Fraction de remplissage bornée 0…1 (pour l'anneau / la barre).
    public var fraction: Double {
        guard objectifML > 0 else { return 0 }
        return min(1, Double(consomméClampé) / Double(objectifML))
    }

    /// Pourcentage réel, arrondi (peut dépasser 100 ; 0 si objectif nul).
    public var pourcent: Int {
        guard objectifML > 0 else { return 0 }
        return Int((Double(consomméClampé) / Double(objectifML) * 100).rounded())
    }

    /// Litres consommés / objectif, avec le séparateur décimal de `locale` : « 1,4 / 2,3 L » en
    /// français, « 1.4 / 2.3 L » en anglais.
    public func libelléValeurs(locale: Locale) -> String {
        "\(Self.litres(consomméClampé, locale)) / \(Self.litres(objectifML, locale)) L"
    }
    public var libelléValeurs: String { libelléValeurs(locale: .current) }
    /// "61 %"
    public var libelléPourcent: String { "\(pourcent) %" }

    private static func litres(_ ml: Int, _ locale: Locale) -> String {
        String(format: "%.1f", locale: locale, (Double(ml) / 100).rounded() / 10)
    }
}
