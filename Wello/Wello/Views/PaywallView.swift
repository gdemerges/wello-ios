import SwiftUI
import WelloKit

/// Liens légaux requis par l'App Store pour un achat.
/// Force-unwrap sûr : ce sont des constantes ASCII valides (jamais issues d'une saisie).
enum WelloLinks {
    /// EULA standard Apple : accepté par App Review, rien à héberger.
    static let conditions = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    /// Site du dépôt `wello-web` (Cloudflare Pages), copie de `docs/legal/privacy-policy.md`.
    static let confidentialité = URL(string: "https://wello.pages.dev/confidentialite")!
}

/// Carte de teasing réutilisable (gating contextuel) : invite à passer Wello+.
struct PremiumGateCard: View {
    // LocalizedStringKey (pas String) : un String rendrait le bénéfice verbatim en français
    // dans les 7 langues — même classe de bug que l'onboarding (fix 4bc7398).
    let bénéfice: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CardContainer {
                HStack(spacing: 14) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(WelloTheme.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(bénéfice)
                            .font(.welloEntête)
                            .foregroundStyle(WelloTheme.ink)
                        // L'essai gratuit est l'argument n° 1 : il doit être visible dès le
                        // verrou, pas découvert au fond du paywall. (Durée alignée sur l'offre
                        // d'intro App Store Connect — à mettre à jour si elle change.)
                        Text("Inclus dans Wello+ — 7 jours d'essai gratuit")
                            .font(.welloProseDouce)
                            .foregroundStyle(WelloTheme.inkSoft)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(WelloTheme.inkSoft.opacity(0.6))
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Ouvre l'offre Wello+")
    }
}

/// Paywall Wello+ : deux offres au choix — abonnement annuel (avec essai gratuit) ou achat à vie.
struct PaywallView: View {
    /// Bénéfice mis en avant selon le point d'entrée (clé de catalogue, pas String verbatim).
    var bénéfice: LocalizedStringKey = "Débloque toutes les fonctionnalités"
    /// Présentation juste après l'onboarding : c'est le moment de plus forte intention
    /// (l'utilisateur vient de découvrir *son* objectif). On y ajoute une sortie explicite
    /// et pleine largeur — exigence App Store 3.1.2, et cohérent avec l'identité calme :
    /// l'offre est proposée une fois, jamais imposée.
    var contexteAccueil: Bool = false

    @Environment(EntitlementStore.self) private var entitlements
    @Environment(\.dismiss) private var dismiss

    @State private var produits: [StoreProduct] = []
    /// Vrai tant que l'App Store n'a pas répondu (hors ligne, il répond par une liste vide).
    @State private var chargement = true
    @State private var sélection: String?
    @State private var enCours = false
    @State private var messageErreur: String?

    // titre en LocalizedStringKey : Text(String) afficherait les avantages en fr partout.
    private static let avantages: [(icon: String, titre: LocalizedStringKey)] = [
        ("clock.arrow.circlepath", "Historique illimité"),
        ("chart.line.uptrend.xyaxis", "Analyses et tendances"),
        ("bell.badge.fill", "Rappels adaptatifs"),
        ("figure.run", "Plan de boisson pour tes séances"),
        ("doc.text.fill", "Rapport PDF pour ton médecin"),
        ("cup.and.saucer.fill", "Boissons personnalisées"),
        ("square.and.arrow.up", "Export CSV de l'historique"),
        ("paintbrush.fill", "Thèmes de couleur"),
    ]

    private var produitSélectionné: StoreProduct? {
        produits.first { $0.id == sélection }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    enTête
                    listeAvantages
                    offres
                    if let messageErreur {
                        Text(messageErreur)
                            .font(.welloProseDouce)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }
                    boutonAchat
                    if contexteAccueil { boutonPlusTard }
                    boutonRestaurer
                    mentionAbonnement
                    liensLégaux
                }
                .padding()
            }
            .welloBackground()
            .navigationTitle("Wello+")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                }
            }
            .task { await charger() }
        }
    }

    private func charger() async {
        chargement = true
        produits = await entitlements.produits()
        // Présélection : l'annuel (offre mise en avant), sinon le premier disponible.
        if sélection == nil {
            sélection = produits.first(where: { $0.kind == .annual })?.id ?? produits.first?.id
        }
        chargement = false
    }

    private var enTête: some View {
        VStack(spacing: 8) {
            Image(systemName: "star.fill")
                .font(.system(size: 40))
                .foregroundStyle(WelloTheme.accentGradient)
                .accessibilityHidden(true)
            Text(bénéfice)
                .font(.welloTitre3)
                .foregroundStyle(WelloTheme.ink)
                .multilineTextAlignment(.center)
            Text("Sans engagement, ou une fois pour toutes.")
                .font(.welloProseDouce)
                .foregroundStyle(WelloTheme.inkSoft)
        }
    }

    private var listeAvantages: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Self.avantages, id: \.icon) { a in
                    HStack(spacing: 12) {
                        Image(systemName: a.icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(WelloTheme.accent)
                            .frame(width: 28)
                        Text(a.titre)
                            .font(.system(.body, design: .rounded))
                            .foregroundStyle(WelloTheme.ink)
                        Spacer()
                    }
                }
            }
        }
    }

    /// Les deux offres, sélectionnables (radio).
    @ViewBuilder private var offres: some View {
        if produits.isEmpty && chargement {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
        } else if produits.isEmpty {
            VStack(spacing: 4) {
                Text("L'App Store ne répond pas. Vérifie ta connexion.")
                    .font(.welloProseDouce)
                    .foregroundStyle(WelloTheme.inkSoft)
                    .multilineTextAlignment(.center)
                Button { Task { await charger() } } label: {
                    Label("Réessayer", systemImage: "arrow.clockwise")
                        .font(.system(.headline, design: .rounded))
                        .foregroundStyle(WelloTheme.accentTexte)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 12) {
                ForEach(produits) { carteOffre($0) }
            }
        }
    }

    private func carteOffre(_ p: StoreProduct) -> some View {
        let choisi = sélection == p.id
        return Button {
            sélection = p.id
        } label: {
            HStack(spacing: 14) {
                Image(systemName: choisi ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(choisi ? WelloTheme.accent : WelloTheme.inkSoft.opacity(0.5))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(p.displayName)
                            .font(.system(.headline, design: .rounded))
                            .foregroundStyle(WelloTheme.ink)
                        if p.kind == .annual {
                            Text("Populaire")
                                .font(.system(.caption2, design: .rounded).weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(WelloTheme.accent.opacity(0.15), in: Capsule())
                                .foregroundStyle(WelloTheme.accentTexte)
                        }
                    }
                    Text(sousTitrePrix(p))
                        .font(.system(.subheadline, design: .rounded))
                        .foregroundStyle(WelloTheme.inkSoft)
                }
                Spacer()
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WelloTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(choisi ? WelloTheme.accent : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(p.displayName), \(sousTitrePrix(p))")
        .accessibilityAddTraits(choisi ? [.isSelected, .isButton] : .isButton)
    }

    /// Ligne de prix sous le nom de l'offre. `String(localized:)` (pas un littéral String) :
    /// la phrase se compose au runtime avec le prix StoreKit, elle doit passer par le catalogue.
    private func sousTitrePrix(_ p: StoreProduct) -> String {
        switch p.kind {
        case .annual:
            if let intro = p.offreIntro { return String(localized: "\(intro), puis \(p.displayPrice)/an") }
            return String(localized: "\(p.displayPrice)/an")
        case .lifetime:
            return String(localized: "\(p.displayPrice) · paiement unique")
        }
    }

    private var boutonAchat: some View {
        Button {
            Task { await acheter() }
        } label: {
            Group {
                if enCours {
                    ProgressView().tint(.white)
                } else {
                    Text(titreBoutonAchat)
                        .font(.system(.headline, design: .rounded))
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(WelloTheme.boutonGradient,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(enCours || produitSélectionné == nil)
        .accessibilityLabel(titreBoutonAchat)
    }

    /// Libellé du bouton principal selon l'offre choisie (localisé : composé au runtime).
    private var titreBoutonAchat: String {
        guard let p = produitSélectionné else { return String(localized: "Débloquer") }
        switch p.kind {
        case .annual:
            return p.offreIntro != nil ? String(localized: "Commencer l'essai gratuit")
                                       : String(localized: "S'abonner — \(p.displayPrice)/an")
        case .lifetime:
            return String(localized: "Débloquer — \(p.displayPrice)")
        }
    }

    /// Sortie explicite du paywall d'accueil : même poids visuel qu'un vrai bouton, jamais
    /// un lien gris minuscule. L'app entière reste utilisable sans Wello+.
    private var boutonPlusTard: some View {
        // Mise en forme dans le label : appliquée au bouton, seul le texte répondait au toucher.
        Button { dismiss() } label: {
            Text("Continuer sans Wello+")
                .font(.system(.headline, design: .rounded))
                .foregroundStyle(WelloTheme.inkSoft)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(WelloTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(enCours)
    }

    private var boutonRestaurer: some View {
        Button("Restaurer mes achats") {
            Task { await restaurer() }
        }
        .font(.system(.subheadline, design: .rounded))
        .frame(minHeight: 44)
        .foregroundStyle(WelloTheme.accentTexte)
        .disabled(enCours)
    }

    /// Divulgation d'abonnement auto-renouvelable exigée par l'App Store.
    private var mentionAbonnement: some View {
        Text("L'abonnement annuel se renouvelle automatiquement sauf annulation au moins 24 h avant la fin de la période en cours ; gère-le ou résilie-le dans les réglages de l'App Store. L'option à vie est un paiement unique, sans renouvellement.")
            .font(.welloLégendeMini2)
            .foregroundStyle(WelloTheme.inkSoft)
            .multilineTextAlignment(.center)
    }

    private var liensLégaux: some View {
        HStack(spacing: 18) {
            Link("Conditions d'utilisation", destination: WelloLinks.conditions)
            Link("Confidentialité", destination: WelloLinks.confidentialité)
        }
        .font(.welloLégendeMini)
        .foregroundStyle(WelloTheme.inkSoft)
    }

    private func acheter() async {
        guard let id = sélection else { return }
        enCours = true
        messageErreur = nil
        defer { enCours = false }
        do {
            switch try await entitlements.acheter(id) {
            case .success: dismiss()
            case .userCancelled: break
            case .pending: messageErreur = String(localized: "Achat en attente de validation.")
            }
        } catch {
            messageErreur = String(localized: "L'achat a échoué. Réessaie plus tard.")
        }
    }

    private func restaurer() async {
        enCours = true
        messageErreur = nil
        defer { enCours = false }
        await entitlements.restaurer()
        if entitlements.isUnlocked(.unlimitedHistory) {
            dismiss()
        } else {
            messageErreur = String(localized: "Aucun achat à restaurer.")
        }
    }
}

#if DEBUG
#Preview("Paywall") {
    PaywallView(bénéfice: "Garde tout ton historique")
        .environment(PreviewSupport.entitlements(.free))
}

#Preview("Paywall — accueil") {
    PaywallView(bénéfice: "Essaie Wello+ gratuitement pendant 7 jours", contexteAccueil: true)
        .environment(PreviewSupport.entitlements(.free))
}
#endif
