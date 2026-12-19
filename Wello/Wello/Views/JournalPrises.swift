import SwiftUI
import WelloKit

/// Prise ouverte en correction. Identité propre plutôt que celle du modèle : SwiftData la remplace à
/// la première sauvegarde, ce qui refermerait la feuille sous les doigts.
struct PriseÀCorriger: Identifiable {
    let id = UUID()
    let prise: HydrationLog
}

/// Ligne d'une prise, commune à l'accueil et au détail d'un jour. Tappable pour corriger, sauf si la
/// prise vient de Santé (elle appartient à une autre app).
struct LignePrise: View {
    let prise: HydrationLog
    let corriger: (HydrationLog) -> Void

    private var deSanté: Bool { prise.source == "healthkit" }

    var body: some View {
        if deSanté {
            contenu.accessibilityElement(children: .combine)
        } else {
            Button { corriger(prise) } label: { contenu }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Corriger cette prise")
        }
    }

    private var contenu: some View {
        // Nom de la boisson dès qu'elle n'est pas de l'eau (même à coefficient 1.0, ex. lait) ;
        // l'effectif n'est montré que quand le coefficient change le compte (≠ 1.0).
        let eau = prise.drink == .water
        return HStack(spacing: 12) {
            Image(systemName: deSanté && eau ? "heart.fill" : prise.drink.icon)
                .foregroundStyle(deSanté && eau ? .pink : WelloTheme.accent)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(eau ? "\(prise.amountML) ml"
                         : "\(prise.amountML) ml de \(prise.drink.libellé.lowercased())")
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(WelloTheme.ink)
                if let sousTitre {
                    Text(sousTitre)
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(WelloTheme.inkSoft)
                }
            }
            Spacer(minLength: 8)
            Text(prise.loggedAt, format: .dateTime.hour().minute())
                .font(.system(.subheadline, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(WelloTheme.inkSoft)
            if !deSanté {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(WelloTheme.inkSoft.opacity(0.55))
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    /// Provenance Santé, ou hydratation effective si le coefficient change le compte.
    private var sousTitre: LocalizedStringKey? {
        if deSanté { return "depuis Santé" }
        if prise.coefficient != 1 { return "≈ \(prise.effectiveML) ml hydratants" }
        return nil
    }
}

/// Carte « Journal du jour » de l'accueil : les dernières prises, corrigeables d'un tap, et l'accès à
/// la journée complète.
struct JournalDuJourCard: View {
    /// Prises du jour, de la plus récente à la plus ancienne (non vide).
    let prises: [HydrationLog]
    let corriger: (HydrationLog) -> Void
    private static let visibles = 4

    var body: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Journal du jour")
                        .font(.welloEntête)
                        .foregroundStyle(WelloTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    NavigationLink {
                        DayDetailView(date: .now)
                    } label: {
                        Text("Tout voir")
                            .font(.system(.subheadline, design: .rounded).weight(.medium))
                            .foregroundStyle(WelloTheme.accentTexte)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                ForEach(prises.prefix(Self.visibles)) { prise in
                    LignePrise(prise: prise, corriger: corriger)
                }
            }
        }
    }
}
