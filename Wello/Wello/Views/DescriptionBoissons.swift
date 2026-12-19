import SwiftUI
import WelloKit

/// Champ « décris ce que tu as bu » de la feuille de saisie (Wello+, appareils avec Apple
/// Intelligence). Les boissons reconnues sont montrées avant d'être ajoutées.
struct DescriptionBoissons: View {
    /// Une seule boisson reconnue : elle remplit la feuille, où tout reste modifiable.
    let surUneBoisson: (BoissonDécrite) -> Void
    /// Plusieurs : ajoutées ensemble, après validation.
    let surAjout: ([BoissonDécrite]) -> Void

    @State private var phrase = ""
    @State private var enCours = false
    @State private var incompris = false
    @State private var reconnues: [BoissonDécrite] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "text.bubble.fill")
                    .foregroundStyle(WelloTheme.accentTexte)
                    .accessibilityHidden(true)
                TextField("Un grand café et une canette…", text: $phrase)
                    .font(.system(.body, design: .rounded))
                    .submitLabel(.done)
                    .onSubmit(comprendre)
                    .onChange(of: phrase) { incompris = false; reconnues = [] }
                    .accessibilityLabel("Décris ce que tu as bu")
                if enCours {
                    ProgressView()
                } else if !phrase.isEmpty && reconnues.isEmpty {
                    Button(action: comprendre) {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                            .foregroundStyle(WelloTheme.accentTexte)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Reconnaître les boissons")
                }
            }
            .frame(minHeight: 44)
            if incompris {
                Text("Je n'ai pas reconnu de boisson. Essaie autrement, ou règle la quantité ci-dessous.")
                    .font(.welloLégendeMini)
                    .foregroundStyle(WelloTheme.inkSoft)
            }
            if !reconnues.isEmpty { liste }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(WelloTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var liste: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(reconnues.enumerated()), id: \.offset) { i, b in
                HStack {
                    Label(b.boisson.libellé, systemImage: b.boisson.icon)
                    Spacer()
                    Text("\(b.ml) ml").foregroundStyle(WelloTheme.inkSoft)
                    Button { reconnues.remove(at: i) } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(WelloTheme.inkSoft.opacity(0.6))
                            .frame(minWidth: 44, minHeight: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Retirer \(b.boisson.libellé)")
                }
                .font(.system(.subheadline, design: .rounded))
                .foregroundStyle(WelloTheme.ink)
            }
            Button { surAjout(reconnues) } label: {
                Text("Ajouter ces boissons")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundStyle(WelloTheme.accentTexte)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(WelloTheme.accent.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.bottom, 6)
    }

    private func comprendre() {
        let demandée = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !demandée.isEmpty, !enCours else { return }
        enCours = true
        Task {
            let boissons = await InterprèteBoissons.interpréter(demandée)
            enCours = false
            // Phrase modifiée pendant l'analyse : ce résultat ne la décrit plus.
            guard phrase.trimmingCharacters(in: .whitespacesAndNewlines) == demandée else { return }
            incompris = boissons.isEmpty
            if boissons.count == 1 { surUneBoisson(boissons[0]) } else { reconnues = boissons }
        }
    }
}
