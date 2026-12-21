import Foundation
import Testing
@testable import WelloKit

@Suite("WidgetProgress")
struct WidgetProgressTests {

    @Test("Mi-parcours : fraction 0.5, 50 %")
    func miParcours() {
        let p = WidgetProgress(consomméML: 1150, objectifML: 2300)
        #expect(p.fraction == 0.5)
        #expect(p.pourcent == 50)
    }

    @Test("Objectif atteint : fraction bridée à 1.0, 100 %")
    func atteint() {
        let p = WidgetProgress(consomméML: 2300, objectifML: 2300)
        #expect(p.fraction == 1.0)
        #expect(p.pourcent == 100)
    }

    @Test("Dépassement : pourcent réel > 100, fraction bridée à 1.0")
    func dépassement() {
        let p = WidgetProgress(consomméML: 2500, objectifML: 2000)
        #expect(p.fraction == 1.0)
        #expect(p.pourcent == 125)
    }

    @Test("Consommé négatif (boisson diurétique) : clampé à 0 %")
    func négatif() {
        let p = WidgetProgress(consomméML: -50, objectifML: 2000)
        #expect(p.fraction == 0.0)
        #expect(p.pourcent == 0)
    }

    @Test("Objectif nul (non configuré) : 0 sans division par zéro")
    func objectifNul() {
        let p = WidgetProgress(consomméML: 500, objectifML: 0)
        #expect(p.fraction == 0.0)
        #expect(p.pourcent == 0)
    }

    private func valeurs(_ consommé: Int, _ objectif: Int, _ langue: String) -> String {
        WidgetProgress(consomméML: consommé, objectifML: objectif).libelléValeurs(locale: Locale(identifier: langue))
    }

    @Test("Libellés : litres au format de la langue, et pourcent")
    func libellés() {
        let p = WidgetProgress(consomméML: 1400, objectifML: 2300)
        #expect(valeurs(1400, 2300, "fr_FR") == "1,4 / 2,3 L")
        #expect(valeurs(1400, 2300, "en_US") == "1.4 / 2.3 L")
        #expect(valeurs(1400, 2300, "ja_JP") == "1.4 / 2.3 L")
        #expect(p.libelléPourcent == "61 %")
    }

    @Test("Formatage litres : un chiffre après la virgule, arrondi")
    func formatLitres() {
        #expect(valeurs(500, 2000, "fr_FR") == "0,5 / 2,0 L")
        #expect(valeurs(1950, 2000, "fr_FR") == "2,0 / 2,0 L")
    }
}
