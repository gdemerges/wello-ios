import OSLog
import UIKit

/// Raccourcis de l'icône (appui long) : un ajout par montant rapide du profil. iOS ouvre l'app pour les
/// exécuter ; la prise est enregistrée à ce moment-là, par le même chemin que celles du widget.
@MainActor
enum RaccourcisIcône {
    private static let type = "Life.Wello.ajout"
    private static let cléML = "ml"

    /// Remplace les raccourcis affichés. Vide tant que l'accueil n'est pas terminé.
    static func publier(montants: [Int]) {
        UIApplication.shared.shortcutItems = éléments(montants: montants)
    }

    /// Dans l'ordre du profil, sans doublon.
    static func éléments(montants: [Int]) -> [UIApplicationShortcutItem] {
        var vus = Set<Int>()
        return montants.filter { vus.insert($0).inserted }.map { ml in
            UIApplicationShortcutItem(type: type, localizedTitle: String(localized: "Ajouter \(ml) ml"),
                                      localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "drop.fill"),
                                      userInfo: [cléML: ml as NSNumber])
        }
    }

    static func montant(_ élément: UIApplicationShortcutItem) -> Int? {
        guard élément.type == type, let ml = (élément.userInfo?[cléML] as? NSNumber)?.intValue,
              (10...3000).contains(ml) else { return nil }
        return ml
    }

    @discardableResult
    static func exécuter(_ élément: UIApplicationShortcutItem) async -> Bool {
        guard let ml = montant(élément) else { return false }
        do {
            _ = try await PriseExterne.enregistrer(ml: ml)
            return true
        } catch {
            WelloLog.données.error("raccourci de l'icône échoué : \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

/// SwiftUI ne transmet pas les raccourcis de l'icône : il faut un délégué de scène.
final class DéléguéApp: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = DéléguéScène.self
        return configuration
    }
}

final class DéléguéScène: NSObject, UIWindowSceneDelegate {
    /// App fermée : le raccourci arrive avec la connexion de la scène.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let élément = options.shortcutItem else { return }
        Task { await RaccourcisIcône.exécuter(élément) }
    }

    /// App déjà lancée.
    func windowScene(_ windowScene: UIWindowScene, performActionFor élément: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        Task { completionHandler(await RaccourcisIcône.exécuter(élément)) }
    }
}
