import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import OSLog
import WelloKit

/// Profil ▸ Sauvegarde : un fichier que l'utilisateur range où il veut, sans compte ni serveur.
/// Gratuit : récupérer ses propres données n'est pas une option payante.
struct SauvegardeSection: View {
    @Environment(HydrationStore.self) private var store
    @Environment(EntitlementStore.self) private var entitlements
    @Environment(DrinkCatalog.self) private var drinks
    @Environment(\.modelContext) private var modelContext
    @State private var partage: SharePayload?
    @State private var choixFichier = false
    @State private var àRestaurer: Sauvegarde?
    @State private var message: Message?

    private struct Message { let titre: LocalizedStringKey; let détail: LocalizedStringKey }

    var body: some View {
        Section {
            ligne("Créer une sauvegarde", icon: "square.and.arrow.up", action: créer)
                // Sur une ligne et non sur la Section : elle les appliquerait à chacune de ses lignes,
                // et la feuille, présentée deux fois, se refermerait aussitôt.
                .sheet(item: $partage, onDismiss: { HydrationExporter.nettoyer() }) { ShareSheet(urls: $0.urls) }
                .fileImporter(isPresented: $choixFichier, allowedContentTypes: [.json]) { lire($0) }
                .confirmationDialog("Restaurer cette sauvegarde ?",
                                    isPresented: Binding(get: { àRestaurer != nil }, set: { if !$0 { àRestaurer = nil } }),
                                    titleVisibility: .visible, presenting: àRestaurer) { s in
                    Button("Restaurer") { restaurer(s) }
                    Button("Annuler", role: .cancel) {}
                } message: { s in
                    Text("Sauvegarde du \(s.crééeLe.formatted(date: .long, time: .omitted)), \(s.prises.count) prises. Ce qui manque sera ajouté, rien ne sera supprimé. Tes réglages seront remplacés.")
                }
                .alert(message?.titre ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } }),
                       presenting: message) { _ in
                    Button("OK", role: .cancel) {}
                } message: { Text($0.détail) }
            ligne("Restaurer une sauvegarde", icon: "square.and.arrow.down") { choixFichier = true }
        } header: {
            Text("Sauvegarde")
                .font(.system(.subheadline, design: .serif).weight(.semibold))
                .foregroundStyle(WelloTheme.ink)
                .textCase(nil)
        } footer: {
            Text("Un fichier avec tes prises, tes objectifs et tes réglages, à garder où tu veux pour changer d'iPhone. Il n'est pas chiffré : range-le en lieu sûr.")
                .font(.welloLégendeMini)
        }
        .listRowBackground(WelloTheme.card)
    }

    private func ligne(_ titre: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(WelloTheme.accentTexte)
                    .frame(width: 30, height: 30)
                    .background(WelloTheme.accentDeep.opacity(0.15), in: Circle())
                    .accessibilityHidden(true)
                Text(titre)
                    .font(.system(.body, design: .rounded))
                    .foregroundStyle(WelloTheme.ink)
                Spacer()
            }
        }
    }

    private func créer() {
        do {
            partage = SharePayload(urls: [try SauvegardeService.créer(dans: modelContext,
                                                                      coefficients: drinks.personnalisés,
                                                                      transpiration: store.transpiration.mesures,
                                                                      journée: store.journéeRéglée,
                                                                      urine: store.urine)])
        } catch {
            WelloLog.données.error("sauvegarde échouée : \(error.localizedDescription, privacy: .public)")
            message = Message(titre: "Sauvegarde impossible", détail: "La création du fichier a échoué. Réessaie.")
        }
    }

    private func lire(_ résultat: Result<URL, Error>) {
        guard case .success(let url) = résultat else { return }
        let accès = url.startAccessingSecurityScopedResource()
        defer { if accès { url.stopAccessingSecurityScopedResource() } }
        do {
            // Taille vérifiée avant lecture : le sélecteur accepte n'importe quel JSON.
            let taille = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard taille <= Sauvegarde.tailleMax else { throw Sauvegarde.Erreur.illisible }
            àRestaurer = try Sauvegarde.décoder(Data(contentsOf: url))
        } catch Sauvegarde.Erreur.tropRécente {
            message = Message(titre: "Restauration impossible",
                              détail: "Cette sauvegarde vient d'une version plus récente de Wello. Mets l'app à jour, puis réessaie.")
        } catch {
            WelloLog.données.error("lecture de sauvegarde échouée : \(error.localizedDescription, privacy: .public)")
            message = Message(titre: "Restauration impossible",
                              détail: "Ce fichier n'est pas une sauvegarde de Wello, ou il est abîmé.")
        }
    }

    private func restaurer(_ s: Sauvegarde) {
        Task {
            do {
                let bilan = try await store.restaurer(s)
                // Les coefficients personnalisés sont une option Wello+ : sans elle, ils resteraient
                // actifs sans pouvoir être modifiés.
                if entitlements.isUnlocked(.customDrinks) { drinks.restaurer(s.coefficients) }
                message = Message(titre: "Sauvegarde restaurée",
                                  détail: "Prises ajoutées : \(bilan.prises). Jours ajoutés : \(bilan.jours).")
            } catch {
                WelloLog.données.error("restauration échouée : \(error.localizedDescription, privacy: .public)")
                message = Message(titre: "Restauration impossible", détail: "Tes données actuelles n'ont pas changé.")
            }
        }
    }
}
