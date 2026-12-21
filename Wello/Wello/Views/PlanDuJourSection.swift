import SwiftUI
import WelloKit

/// Suite de la journée, sous la barre de rythme : la prochaine prise (quand, combien), et au toucher
/// toutes celles prévues jusqu'au coucher.
struct PlanDuJourSection: View {
    let plan: PlanDuJour
    let maintenant: Date
    @State private var déplié = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let prochaine = plan.prochaine {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { déplié.toggle() }
                } label: {
                    entête(prochaine)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(déplié ? "Masque la suite de la journée" : "Affiche la suite de la journée")

                if déplié { détail }
            }
            .padding(16)
            .background(WelloTheme.accent.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func entête(_ prochaine: PriseConseillée) -> some View {
        HStack(spacing: 12) {
            Image(systemName: plan.estPourMaintenant(maintenant) ? "drop.fill" : "clock.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(WelloTheme.accentTexte)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if plan.estPourMaintenant(maintenant) {
                        Text("Bois \(prochaine.ml) ml maintenant")
                    } else {
                        Text("Prochain verre à \(heure(prochaine.date)) : \(prochaine.ml) ml")
                    }
                }
                .font(.system(.headline, design: .rounded))
                .foregroundStyle(WelloTheme.ink)
                Text(suite)
                    .font(.welloLégendeMini)
                    .foregroundStyle(WelloTheme.inkSoft)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Image(systemName: "chevron.down")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(WelloTheme.inkSoft)
                .rotationEffect(.degrees(déplié ? 180 : 0))
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var suite: LocalizedStringKey {
        let autres = plan.prises.count - 1
        guard autres > 0, let dernière = plan.prises.last else {
            return plan.suffisant ? "Le dernier de la journée" : "Puis on s'arrête là pour ce soir"
        }
        return autres == 1 ? "Puis un autre à \(heure(dernière.date))"
                           : "Puis \(autres) autres jusqu'à \(heure(dernière.date))"
    }

    private var détail: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlowLayout(spacing: 8) {
                ForEach(plan.prises) { prise in
                    HStack(spacing: 6) {
                        Text(heure(prise.date))
                            .foregroundStyle(WelloTheme.inkSoft)
                        Text("\(prise.ml) ml")
                            .fontWeight(.semibold)
                            .foregroundStyle(WelloTheme.ink)
                    }
                    .font(.system(.footnote, design: .rounded))
                    .monospacedDigit()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(WelloTheme.card, in: Capsule())
                    .accessibilityElement(children: .combine)
                }
            }
            Text(plan.suffisant
                 ? "Le plan suit ce que tu bois et s'arrête une heure avant ton coucher."
                 : "Il manquera environ \(plan.restantML - plan.prévuML) ml ce soir. Mieux vaut ça que tout boire d'un coup.")
                .font(.welloLégendeMini)
                .foregroundStyle(WelloTheme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func heure(_ date: Date) -> String { date.formatted(.dateTime.hour().minute()) }
}

#if DEBUG
#Preview {
    VStack(spacing: 16) {
        PlanDuJourSection(plan: PlanDuJour(objectifML: 2000, consomméML: 250, maintenant: .now), maintenant: .now)
        PlanDuJourSection(plan: PlanDuJour(objectifML: 2000, consomméML: 1500, maintenant: .now), maintenant: .now)
    }
    .padding()
    .welloBackground()
}
#endif
