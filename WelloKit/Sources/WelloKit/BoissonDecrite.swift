import Foundation

/// Contenant cité dans une phrase (« une canette », « un expresso »).
public enum Contenant: String, Sendable, CaseIterable {
    case espresso, cup, mug, smallGlass, glass, largeGlass, can, pint, bottle, flask

    /// Volume usuel (ml). Le verre dépend de ce qu'on y sert.
    public func volumeML(pour boisson: DrinkType) -> Int {
        switch (self, boisson) {
        case (.smallGlass, .spirits), (.glass, .spirits): return 40
        case (.largeGlass, .spirits): return 60
        case (.smallGlass, .wine): return 100
        case (.glass, .wine): return 125
        case (.largeGlass, .wine): return 175
        case (.bottle, .beer): return 330
        case (.bottle, .wine): return 750
        default: break
        }
        switch self {
        case .espresso: return 40
        case .cup: return 150
        case .mug: return 300
        case .smallGlass: return 150
        case .glass: return 250
        case .largeGlass: return 330
        case .can: return 330
        case .pint: return 500
        case .bottle: return 500
        case .flask: return 750
        }
    }
}

/// Une boisson reconnue dans une phrase, prête à être proposée à l'utilisateur.
public struct BoissonDécrite: Sendable, Equatable {
    public let boisson: DrinkType
    public let ml: Int
    public init(boisson: DrinkType, ml: Int) {
        self.boisson = boisson
        self.ml = ml
    }

    static let bornesML = 10...3000
    /// Au-delà, le modèle a déraillé plus probablement que l'utilisateur n'a tout bu.
    static let nombreMax = 8

    /// Le modèle de langue **reconnaît** (boisson, contenant, nombre) ; les volumes, eux, viennent
    /// d'ici. Un volume cité dans la phrase l'emporte sur celui du contenant. `nil` si incohérent.
    public static func depuis(boisson: String, contenant: String?, volumeCité: Int?, nombre: Int) -> BoissonDécrite? {
        guard let type = DrinkType(rawValue: boisson), (1...20).contains(nombre) else { return nil }
        let unité: Int
        if let volumeCité, volumeCité > 0 {
            guard volumeCité <= bornesML.upperBound else { return nil }
            unité = volumeCité
        } else {
            unité = (contenant.flatMap(Contenant.init(rawValue:)) ?? parDéfaut(type)).volumeML(pour: type)
        }
        let total = unité * nombre
        return bornesML.contains(total) ? BoissonDécrite(boisson: type, ml: total) : nil
    }

    /// Volume à retenir pour une boisson, d'après ce que la phrase dit vraiment ; `nil` = s'en
    /// remettre au contenant. Le modèle invente des volumes (« un grand café » → 1000 ml) et en
    /// oublie (« 33 cl de bière » → 0) : `annoncé` n'est donc cru que si la phrase le confirme.
    public static func volumeRetenu(annoncé: Int, dans phrase: String, seuleBoisson: Bool) -> Int? {
        let cités = volumesCités(dans: phrase)
        if seuleBoisson, cités.count == 1 { return Int(cités[0].rounded()) }
        if cités.contains(where: { abs($0 - Double(annoncé)) <= max(5, $0 * 0.05) }) { return annoncé }
        // Écrit en toutes lettres (« un demi-litre ») : le modèle est seul à pouvoir le convertir.
        let enLettres = ["litre", "liter", "litro", "リットル", "升"].contains { phrase.lowercased().contains($0) }
        return cités.isEmpty && enLettres && annoncé > 0 ? annoncé : nil
    }

    /// Volumes écrits en chiffres avec leur unité, en ml.
    static func volumesCités(dans phrase: String) -> [Double] {
        let nombreEtUnité = #/(\d+(?:[.,]\d+)?)\s*(ml|cl|dl|fl|oz|l(?!\p{L})|lit|mil|cent|ミリ|リットル|毫升|升)/#
        return phrase.lowercased().matches(of: nombreEtUnité).compactMap { m in
            // Borné : « 99999999999999999999 l » ne doit pas déborder à la conversion en Int.
            guard let n = Double(m.1.replacingOccurrences(of: ",", with: ".")), n < 100_000 else { return nil }
            switch m.2 {
            case "ml", "mil", "ミリ", "毫升": return n
            case "cl", "cent": return n * 10
            case "dl": return n * 100
            case "fl", "oz": return n * 29.57
            default: return n * 1000
            }
        }
    }

    /// Contenant supposé quand la phrase n'en cite aucun (« un café », « une bière »).
    static func parDéfaut(_ type: DrinkType) -> Contenant {
        switch type {
        case .coffee, .tea, .herbalTea: return .cup
        case .soda, .energy: return .can
        default: return .glass
        }
    }
}
