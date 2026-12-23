import SwiftUI
import WelloKit

/// Teintes du thème choisi sur l'iPhone. Sur fond noir, les textes prennent la teinte claire.
private extension AppTheme {
    func couleur(_ hex: UInt) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
    }
    var accent: Color { couleur(palette.accent) }
    var gradient: LinearGradient {
        LinearGradient(colors: [accent, couleur(palette.accentDeep)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Anneau de progression (repris du widget).
private struct Ring: View {
    let fraction: Double
    let thème: AppTheme
    var body: some View {
        ZStack {
            Circle().stroke(thème.accent.opacity(0.18), lineWidth: 9)
            Circle()
                .trim(from: 0, to: max(0.001, fraction))
                .stroke(thème.gradient, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// Écran principal de l'app Watch : jauge + 3 boutons d'ajout rapide + annuler.
struct WatchMainView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            if store.configuré {
                VStack(spacing: 10) {
                    ZStack {
                        Ring(fraction: store.progress.fraction, thème: store.thème)
                        VStack(spacing: 1) {
                            Text(store.progress.libelléPourcent)
                                .font(.system(.title3, design: .rounded).weight(.bold))
                                .foregroundStyle(store.thème.accent)
                            Text(store.progress.libelléValeurs)
                                .font(.system(.caption2, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(height: 92)

                    HStack(spacing: 6) {
                        ForEach(Array(store.quickAdds.enumerated()), id: \.offset) { _, ml in
                            Button { store.ajouter(ml: ml) } label: {
                                Text("+\(ml)")
                                    .font(.system(.footnote, design: .rounded).weight(.bold))
                                    .frame(maxWidth: .infinity)
                            }
                            .tint(store.thème.accent)
                        }
                    }

                    Button("Annuler", systemImage: "arrow.uturn.backward") {
                        store.annulerDernière()
                    }
                    .font(.caption2)
                    .tint(.secondary)
                    .disabled(!store.peutAnnuler)
                }
                .padding(.horizontal, 4)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "drop").font(.title).foregroundStyle(store.thème.accent)
                    Text("Ouvre Wello sur l'iPhone")
                        .font(.footnote).multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
        }
        .navigationTitle("Wello")
        .task { await store.démarrer() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.démarrer() } }
        }
    }
}
