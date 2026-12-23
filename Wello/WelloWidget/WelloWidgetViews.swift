import AppIntents
import WidgetKit
import SwiftUI
import WelloKit

/// Teintes du widget : celles du thème choisi dans l'app (lu dans l'App Group).
enum WidgetTheme {
    static func couleur(_ hex: UInt) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
    }
    private static var palette: ThemePalette { WelloShared.thème.palette }

    static var accent: Color { couleur(palette.accent) }
    /// Texte : lisible sur fond clair comme sombre.
    static var texte: Color {
        let p = palette
        return Color(uiColor: UIColor { UIColor(couleur($0.userInterfaceStyle == .dark ? p.texteSombre : p.texteClair)) })
    }
    /// Fond de bouton sous un texte blanc.
    static var bouton: Color { couleur(palette.texteClair) }
    static var gradient: LinearGradient {
        LinearGradient(colors: [accent, couleur(palette.accentDeep)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Aiguille selon la famille de widget.
struct WelloWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WelloEntry

    var body: some View {
        switch family {
        case .accessoryCircular:    AccessoryView(entry: entry)
        case .accessoryRectangular: RectangularView(entry: entry)
        case .accessoryInline:      InlineView(entry: entry)
        case .systemMedium:         MediumView(entry: entry)
        default:                    SmallView(entry: entry)
        }
    }
}

/// Anneau de progression réutilisable.
private struct Ring: View {
    let fraction: Double
    var lineWidth: CGFloat = 10
    var body: some View {
        ZStack {
            Circle().stroke(WidgetTheme.accent.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, fraction))
                .stroke(WidgetTheme.gradient,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// Prochaine prise conseillée, ou rien quand il n'y a plus rien à conseiller.
private struct ProchainePrise: View {
    let entry: WelloEntry
    var body: some View {
        if let p = entry.prochaine {
            Group {
                if p.date.timeIntervalSince(entry.date) < 5 * 60 {
                    Text("\(p.ml) ml maintenant")
                } else {
                    Text("\(p.ml) ml à \(p.date.formatted(.dateTime.hour().minute()))")
                }
            }
            .font(.system(.caption, design: .rounded).weight(.semibold))
            .foregroundStyle(WidgetTheme.texte)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }
}

/// Petit widget (accueil) : anneau, valeurs, prochaine prise et ajout du verre habituel.
private struct SmallView: View {
    let entry: WelloEntry
    var body: some View {
        if entry.configuré {
            let ml = entry.quickAdds.dropFirst().first ?? 250
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ZStack {
                        Ring(fraction: entry.progress.fraction, lineWidth: 8)
                        Text(entry.progress.libelléPourcent)
                            .font(.system(.footnote, design: .rounded).weight(.bold))
                            .foregroundStyle(WidgetTheme.texte)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(10)
                    }
                    Button(intent: AddWaterIntent(amountML: ml)) {
                        VStack(spacing: 1) {
                            Image(systemName: "plus").font(.system(size: 13, weight: .bold))
                            Text(verbatim: "\(ml)")
                                .font(.system(.footnote, design: .rounded).weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(WidgetTheme.bouton, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Ajouter \(ml) millilitres")
                }
                .frame(maxHeight: 66)
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.progress.libelléValeurs)
                        .font(.system(.caption, design: .rounded).weight(.semibold))
                        .foregroundStyle(.secondary)
                    ProchainePrise(entry: entry)
                }
            }
        } else {
            NonConfiguré()
        }
    }
}

/// Widget moyen (accueil) : valeurs + barre + 3 boutons d'ajout rapide (interactif).
private struct MediumView: View {
    let entry: WelloEntry
    var body: some View {
        if entry.configuré {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Wello", systemImage: "drop.fill")
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .foregroundStyle(WidgetTheme.texte)
                    Spacer()
                    Text("\(entry.progress.libelléValeurs) · \(entry.progress.libelléPourcent)")
                        .font(.system(.caption, design: .rounded).weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: entry.progress.fraction)
                        .tint(WidgetTheme.accent)
                    ProchainePrise(entry: entry)
                }
                HStack(spacing: 8) {
                    ForEach(Array(entry.quickAdds.enumerated()), id: \.offset) { _, ml in
                        Button(intent: AddWaterIntent(amountML: ml)) {
                            Text("+\(ml)")
                                .font(.system(.subheadline, design: .rounded).weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(WidgetTheme.bouton)
                    }
                }
            }
            .padding(4)
        } else {
            NonConfiguré()
        }
    }
}

/// Accessoire écran verrouillé : anneau teinté + pourcent. Affichage seul.
private struct AccessoryView: View {
    let entry: WelloEntry
    var body: some View {
        Gauge(value: entry.configuré ? entry.progress.fraction : 0) {
            Image(systemName: "drop.fill")
        } currentValueLabel: {
            Text(entry.configuré ? entry.progress.libelléPourcent : "—")
        }
        .gaugeStyle(.accessoryCircular)
    }
}

/// Accessoire rectangulaire (écran verrouillé) : titre + valeurs + barre de progression.
private struct RectangularView: View {
    let entry: WelloEntry
    var body: some View {
        if entry.configuré {
            VStack(alignment: .leading, spacing: 3) {
                Label("Hydratation", systemImage: "drop.fill")
                    .font(.system(.caption, design: .rounded).weight(.semibold))
                Text("\(entry.progress.libelléValeurs) · \(entry.progress.libelléPourcent)")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(.secondary)
                Gauge(value: entry.progress.fraction) { EmptyView() }
                    .gaugeStyle(.accessoryLinearCapacity)
            }
            .widgetAccentable()
        } else {
            Label("Ouvre Wello", systemImage: "drop")
                .font(.system(.caption, design: .rounded).weight(.semibold))
        }
    }
}

/// Accessoire en ligne (écran verrouillé / au-dessus de l'heure) : une seule ligne texte + icône.
private struct InlineView: View {
    let entry: WelloEntry
    var body: some View {
        if entry.configuré {
            Label("\(entry.progress.libelléValeurs) · \(entry.progress.libelléPourcent)",
                  systemImage: "drop.fill")
        } else {
            Label("Ouvre Wello", systemImage: "drop")
        }
    }
}

/// État « pas encore configuré » (sexe non renseigné / objectif non calculé).
private struct NonConfiguré: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "drop")
                .font(.title2)
                .foregroundStyle(WidgetTheme.accent)
            Text("Ouvre Wello")
                .font(.system(.caption, design: .rounded).weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }
}

#if DEBUG
#Preview("Petit", as: .systemSmall) { WelloWidget() } timeline: { WelloEntry.placeholder }
#Preview("Moyen", as: .systemMedium) { WelloWidget() } timeline: { WelloEntry.placeholder }
#Preview("Accessoire circulaire", as: .accessoryCircular) { WelloWidget() } timeline: { WelloEntry.placeholder }
#Preview("Accessoire rectangulaire", as: .accessoryRectangular) { WelloWidget() } timeline: { WelloEntry.placeholder }
#Preview("Accessoire en ligne", as: .accessoryInline) { WelloWidget() } timeline: { WelloEntry.placeholder }
#endif
