import Foundation

/// Features pouvant être réservées à Wello+. Couvre dès maintenant tout le périmètre prévu
/// pour que chaque feature ultérieure n'ait qu'à brancher son gating, sans toucher l'infra.
public enum PremiumFeature: String, Sendable, CaseIterable {
    case unlimitedHistory
    case analytics
    case customDrinks
    case advancedTuning
    case export
    case themes
    case adaptiveReminders
    case widget
    /// Conseil pour la prochaine séance. Le test de transpiration et son résultat sont gratuits.
    case sportPlan
    /// PDF pour le médecin. Le recueil des urines et son conseil sont gratuits.
    case medicalReport
}

/// Palier d'accès de l'utilisateur.
public enum EntitlementStatus: Sendable, Equatable {
    case free
    case plus
}

/// Table palier → features, en un seul endroit testable.
/// Le cœur gratuit (calcul, saisie, jauge, historique 7 j) n'est pas une `PremiumFeature`.
public struct Entitlements: Sendable {
    public let status: EntitlementStatus

    public init(status: EntitlementStatus) {
        self.status = status
    }

    public func isUnlocked(_ feature: PremiumFeature) -> Bool {
        switch status {
        case .plus: return true
        case .free: return false
        }
    }
}

/// Borne basse de l'historique visible. `nil` = illimité (Wello+).
/// En gratuit : début du jour 6 jours avant aujourd'hui → 7 jours calendaires inclus.
public func historyVisibleSince(status: EntitlementStatus,
                                now: Date,
                                calendar: Calendar = .current) -> Date? {
    switch status {
    case .plus:
        return nil
    case .free:
        let débutAujourdhui = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -6, to: débutAujourdhui) ?? débutAujourdhui // repli sûr : en cas d'échec calendaire, n'affiche qu'aujourd'hui (jamais illimité)
    }
}

/// Décide si un droit Wello+ mis en cache est **prouvé** révolu, à partir de la dernière transaction
/// connue de chaque produit. StoreKit n'émet aucune transaction à l'expiration d'un abonnement : il
/// faut donc la constater soi-même. À n'appeler que si aucun droit courant n'a été trouvé.
public enum ValiditéDroit {
    /// Délai laissé après l'expiration : un renouvellement peut ne pas être encore connu d'un
    /// appareil hors ligne, et on ne verrouille pas un client qui paie.
    public static let tolérance: TimeInterval = 2 * 86_400

    public struct Transaction: Sendable, Equatable {
        public let expiration: Date?
        public let révocation: Date?
        public init(expiration: Date?, révocation: Date?) {
            self.expiration = expiration
            self.révocation = révocation
        }
    }

    /// Faux sans transaction connue : un scan vide (hors ligne, 1ᵉʳ lancement) ne prouve rien.
    public static func estRévolu(_ transactions: [Transaction], maintenant: Date) -> Bool {
        guard !transactions.isEmpty else { return false }
        return transactions.allSatisfy { t in
            if t.révocation != nil { return true }
            guard let expiration = t.expiration else { return false }   // achat à vie
            return maintenant > expiration.addingTimeInterval(tolérance)
        }
    }
}
