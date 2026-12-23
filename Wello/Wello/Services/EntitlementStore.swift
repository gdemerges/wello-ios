import Foundation
import WelloKit

/// Source de vérité du statut premium pour les vues. Injecté via `.environment`.
/// Lit StoreKit au démarrage, écoute les transactions, et cache le dernier statut connu
/// en UserDefaults pour afficher l'UI correcte dès le lancement (avant la résolution async).
@MainActor
@Observable
final class EntitlementStore {
    private let store: StoreServicing
    private(set) var status: EntitlementStatus
    private var updatesTask: Task<Void, Never>?
    private var démarré = false

    private static let cacheKey = "wello.premium.status"

    init(store: StoreServicing) {
        self.store = store
        // Dernier statut connu : évite de verrouiller un client payant le temps de la résolution.
        self.status = (UserDefaults.standard.string(forKey: Self.cacheKey) == "plus") ? .plus : .free
    }

    /// Vrai si la feature est débloquée au palier courant.
    func isUnlocked(_ feature: PremiumFeature) -> Bool {
        Entitlements(status: status).isUnlocked(feature)
    }

    /// À appeler une fois au démarrage : résout le statut réel et écoute les transactions.
    /// Idempotent : le drapeau est posé avant le premier `await` (l'isolation @MainActor sérialise
    /// le préfixe synchrone), donc même deux appels concurrents ne lancent qu'une seule écoute.
    func démarrer() async {
        guard !démarré else { return }
        démarré = true
        await réévaluer()
        updatesTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.store.observerTransactions()
            for await nouveau in stream {
                await self.confirmer(nouveau)
            }
        }
    }

    /// Relit le droit courant. À appeler au démarrage et à chaque retour au premier plan : une
    /// expiration ne produit **aucune** transaction, le flux `observerTransactions` n'en dit rien.
    /// On ne rétrograde jamais sur un simple scan vide (hors ligne, 1er lancement) : seulement si
    /// les transactions connues prouvent que le droit est révolu (`ValiditéDroit`).
    func réévaluer() async {
        await confirmer(store.statutActuel())
    }

    /// Règle unique de changement de palier, quelle que soit l'origine du scan.
    private func confirmer(_ scan: EntitlementStatus) async {
        if scan == .plus {
            appliquer(.plus)
        } else if status == .plus,
                  ValiditéDroit.estRévolu(await store.transactionsConnues(), maintenant: .now) {
            appliquer(.free)
        }
    }

    /// Produits Wello+ (prix localisés) pour le paywall : abonnement annuel + achat à vie.
    func produits() async -> [StoreProduct] {
        await store.produits()
    }

    /// Lance l'achat du produit donné ; met à jour le statut en cas de succès.
    func acheter(_ productID: String) async throws -> PurchaseOutcome {
        let résultat = try await store.acheter(productID)
        if résultat == .success { appliquer(.plus) }
        return résultat
    }

    /// Restaure les achats et met à jour le statut. Hors ligne, un scan vide ne verrouille pas.
    func restaurer() async {
        await confirmer(store.restaurer())
    }

    private func appliquer(_ nouveau: EntitlementStatus) {
        status = nouveau
        UserDefaults.standard.set(nouveau == .plus ? "plus" : "free", forKey: Self.cacheKey)
    }
}
