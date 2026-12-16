import Foundation
import Testing
@testable import WelloKit

@Suite("AppTheme")
struct AppThemeTests {

    @Test("4 thèmes, raw values stables (persistance)")
    func casEtRawValues() {
        #expect(AppTheme.allCases.count == 4)
        #expect(AppTheme.allCases.map(\.rawValue) == ["glacier", "aurore", "menthe", "crepuscule"])
    }

    @Test("Seul glacier est gratuit")
    func gratuité() {
        #expect(AppTheme.glacier.estGratuit)
        for theme in AppTheme.allCases where theme != .glacier {
            #expect(!theme.estGratuit, "\(theme.rawValue) ne devrait pas être gratuit")
        }
    }

    @Test("alternateIconName nil uniquement pour glacier")
    func iconeAlternative() {
        #expect(AppTheme.glacier.alternateIconName == nil)
        for theme in AppTheme.allCases where theme != .glacier {
            #expect(theme.alternateIconName != nil, "\(theme.rawValue) doit avoir une icône alternative")
        }
    }

    @Test("Palettes toutes distinctes")
    func palettesDistinctes() {
        let palettes = AppTheme.allCases.map(\.palette)
        for i in palettes.indices {
            for j in palettes.indices where j > i {
                #expect(palettes[i] != palettes[j], "palettes identiques aux index \(i) et \(j)")
            }
        }
    }

    @Test("glacier conserve la palette historique (non-régression)")
    func glacierInchangé() {
        #expect(AppTheme.glacier.palette == ThemePalette(accent: 0x4FB0E5, accentDeep: 0x2E8BC9,
                                                         waterTop: 0x86D7F5, waterBottom: 0x3FA3E0,
                                                          texteClair: 0x246E9F, texteSombre: 0x4FB0E5))
    }

    /// Contraste WCAG entre deux couleurs 0xRRGGBB.
    private func contraste(_ a: UInt, _ b: UInt) -> Double {
        func lum(_ h: UInt) -> Double {
            func c(_ d: UInt) -> Double {
                let v = Double((h >> d) & 0xFF) / 255
                return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * c(16) + 0.7152 * c(8) + 0.0722 * c(0)
        }
        return (max(lum(a), lum(b)) + 0.05) / (min(lum(a), lum(b)) + 0.05)
    }

    @Test("Teintes de texte lisibles (≥ 4,5:1) sur les fonds de l'app, dans chaque thème",
          arguments: AppTheme.allCases)
    func contrasteTexte(thème: AppTheme) {
        let p = thème.palette
        for fond: UInt in [0xFFFFFF, 0xF2F9FF] { #expect(contraste(p.texteClair, fond) >= 4.5) }
        for fond: UInt in [0x132231, 0x0A141F] { #expect(contraste(p.texteSombre, fond) >= 4.5) }
    }
}
