import ActivityKit
import WidgetKit
import SwiftUI
import WelloKit

/// Live Activity d'hydratation : progression du jour sur l'écran verrouillé et dans la
/// Dynamic Island. Rendue par l'extension widget, alimentée par l'app via `LiveActivityManager`.
struct HydrationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HydrationActivityAttributes.self) { context in
            écranVerrouillé(context.state)
                .padding()
                .activityBackgroundTint(Color.black.opacity(0.35))
                .activitySystemActionForegroundColor(teinte(context.state))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(context.state.consomméML) ml", systemImage: "drop.fill")
                        .font(.system(.body, design: .rounded).weight(.semibold))
                        .foregroundStyle(teinte(context.state))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("Objectif \(context.state.objectifML) ml")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ProgressView(value: context.state.progression)
                        .tint(teinte(context.state))
                        .accessibilityLabel("Hydratation du jour")
                        .accessibilityValue("\(pourcent(context.state.progression))")
                }
            } compactLeading: {
                Image(systemName: context.state.atteint ? "checkmark.seal.fill" : "drop.fill")
                    .foregroundStyle(teinte(context.state))
            } compactTrailing: {
                Text(pourcent(context.state.progression))
                    .font(.system(.caption2, design: .rounded).weight(.semibold))
            } minimal: {
                Image(systemName: "drop.fill").foregroundStyle(teinte(context.state))
            }
            .keylineTint(teinte(context.state))
        }
    }

    /// Vue de l'écran verrouillé / bannière.
    private func écranVerrouillé(_ s: HydrationActivityAttributes.ContentState) -> some View {
        HStack(spacing: 14) {
            Image(systemName: s.atteint ? "checkmark.seal.fill" : "drop.fill")
                .font(.system(size: 30))
                .foregroundStyle(teinte(s))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(s.atteint ? "Objectif atteint 🎉" : "Hydratation du jour")
                    .font(.system(.headline, design: .rounded))
                Text("\(s.consomméML) / \(s.objectifML) ml")
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(.secondary)
                ProgressView(value: s.progression).tint(teinte(s))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(s.atteint
            ? "Objectif d'hydratation atteint : \(s.consomméML) sur \(s.objectifML) millilitres"
            : "Hydratation du jour : \(s.consomméML) sur \(s.objectifML) millilitres, \(pourcent(s.progression))")
    }

    /// Fond toujours sombre (écran verrouillé teinté, Dynamic Island) : teinte claire du thème.
    private func teinte(_ s: HydrationActivityAttributes.ContentState) -> Color {
        let thème = s.themeRaw.flatMap(AppTheme.init(rawValue:)) ?? WelloShared.thème
        return WidgetTheme.couleur(thème.palette.texteSombre)
    }

    private func pourcent(_ p: Double) -> String { "\(Int((p * 100).rounded()))%" }
}
