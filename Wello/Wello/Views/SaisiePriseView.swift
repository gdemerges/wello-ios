import SwiftUI
import WelloKit

/// Feuille d'une prise : ajout (maintenant, plus tôt dans la journée ou un jour passé) ou
/// correction. Eau seule en gratuit (+ teasing), choix de la boisson en Wello+.
struct SaisiePriseView: View {
    enum Mode {
        case ajout(jour: Date)
        case correction(HydrationLog)
    }

    private let mode: Mode
    private let plage: ClosedRange<Date>
    /// Boisson et coefficient d'origine d'une prise corrigée : le coefficient reste celui du jour
    /// de la saisie tant que la boisson ne change pas.
    private let origine: (drink: DrinkType, coefficient: Double)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var tailleTexte
    @Environment(HydrationStore.self) private var store
    @Environment(EntitlementStore.self) private var entitlements
    @Environment(DrinkCatalog.self) private var drinks
    @ScaledMetric(relativeTo: .largeTitle) private var tailleNombre: CGFloat = 54
    @State private var ml: Int
    @State private var drink: DrinkType
    @State private var heure: Date
    /// Sans réglage de l'heure, un ajout du jour est daté de sa validation, pas de l'ouverture.
    @State private var heureRéglée = false
    @State private var paywall = false

    private static let bornes = 10...3000
    private static let contenances = [100, 200, 330, 500, 750, 1000]

    init(_ mode: Mode) {
        self.mode = mode
        let maintenant = Date.now
        switch mode {
        case .ajout(let jour):
            plage = HeurePrise.plage(jour: jour, maintenant: maintenant)
            origine = nil
            _ml = State(initialValue: 300)
            _drink = State(initialValue: .water)
            _heure = State(initialValue: HeurePrise.parDéfaut(jour: jour, maintenant: maintenant))
        case .correction(let prise):
            plage = HeurePrise.plage(jour: prise.loggedAt, maintenant: maintenant)
            origine = (prise.drink, prise.coefficient)
            _ml = State(initialValue: prise.amountML)
            _drink = State(initialValue: prise.drink)
            _heure = State(initialValue: prise.loggedAt)
        }
    }

    private var parDescription: Bool { premium && !corrige && InterprèteBoissons.disponible }
    private var premium: Bool { entitlements.isUnlocked(.customDrinks) }
    private var corrige: Bool { if case .correction = mode { true } else { false } }
    private var coefficient: Double {
        if let origine, origine.drink == drink { return origine.coefficient }
        return drinks.coefficient(for: drink)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if parDescription {
                        DescriptionBoissons(surUneBoisson: { ml = $0.ml; drink = $0.boisson },
                                            surAjout: ajouter)
                    }
                    quantité
                    contenances
                    if premium { boissons }
                    if coefficient != 1 { effetHydratation }
                    ligneHeure
                    if !premium && !corrige {
                        PremiumGateCard(bénéfice: "Café, thé, alcool… au-delà de l'eau") { paywall = true }
                    }
                    if corrige { boutonSupprimer }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) { boutonValider }
            .welloBackground()
            .navigationTitle(titre)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
            }
            .sheet(isPresented: $paywall) {
                PaywallView(bénéfice: "Bois ce que tu veux, compté juste")
            }
        }
        .presentationDetents(tailleTexte.isAccessibilitySize ? [.large] : [.height(parDescription ? 590 : 510), .large])
    }

    private var titre: LocalizedStringKey {
        if corrige { return "Corriger la prise" }
        return premium ? "Ajouter une boisson" : "Ajouter de l'eau"
    }

    // MARK: Quantité

    private var quantité: some View {
        HStack {
            cran("minus", -10)
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(ml)")
                    .font(.system(size: tailleNombre, weight: .bold, design: .rounded))
                    .foregroundStyle(WelloTheme.ink)
                    .contentTransition(.numericText(value: Double(ml)))
                Text("ml")
                    .font(.system(.title3, design: .rounded).weight(.medium))
                    .foregroundStyle(WelloTheme.inkSoft)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            Spacer(minLength: 8)
            cran("plus", 10)
        }
        .animation(.snappy(duration: 0.2), value: ml)
        .sensoryFeedback(.selection, trigger: ml)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Quantité")
        .accessibilityValue("\(ml) millilitres")
        .accessibilityAdjustableAction { sens in
            switch sens {
            case .increment: ajuster(50)
            case .decrement: ajuster(-50)
            @unknown default: break
            }
        }
    }

    /// Bouton ± : maintenu, il se répète.
    private func cran(_ icon: String, _ pas: Int) -> some View {
        Button { ajuster(pas) } label: {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(WelloTheme.accentTexte)
                .frame(width: 52, height: 52)
                .background(WelloTheme.accent.opacity(0.14), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
    }

    private func ajuster(_ pas: Int) {
        ml = min(max(ml + pas, Self.bornes.lowerBound), Self.bornes.upperBound)
    }

    @ViewBuilder private var contenances: some View {
        if tailleTexte.isAccessibilitySize {
            FlowLayout(spacing: 8) { pastillesContenance }
        } else {
            HStack(spacing: 6) { pastillesContenance }
        }
    }

    private var pastillesContenance: some View {
        ForEach(Self.contenances, id: \.self) { valeur in
            Button { ml = valeur } label: {
                Text("\(valeur)")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, tailleTexte.isAccessibilitySize ? 14 : 4)
                    .frame(maxWidth: tailleTexte.isAccessibilitySize ? nil : .infinity, minHeight: 44)
                    .modifier(Pastille(choisie: ml == valeur))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(valeur) millilitres")
            .accessibilityAddTraits(ml == valeur ? .isSelected : [])
        }
    }

    // MARK: Boisson (Wello+)

    private var boissons: some View {
        ScrollViewReader { défilement in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(DrinkType.allCases, id: \.self) { d in
                        Button { drink = d } label: {
                            Label(d.libellé, systemImage: d.icon)
                                .font(.system(.subheadline, design: .rounded).weight(.medium))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .modifier(Pastille(choisie: drink == d))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(drink == d ? .isSelected : [])
                        .id(d)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .onAppear { défilement.scrollTo(drink, anchor: .center) }
        }
    }

    /// Effet réel de la boisson choisie : elle n'hydrate pas toujours à 100 %, certaines ne comptent
    /// pas, d'autres retirent de l'eau (spiritueux).
    @ViewBuilder private var effetHydratation: some View {
        let effectif = effectiveHydrationML(volumeML: ml, coefficient: coefficient)
        let pourcent = Int((coefficient * 100).rounded())
        if coefficient < 0 {
            effetLigne("exclamationmark.triangle.fill", .orange,
                       "Boisson déshydratante — retranche ≈ \(-effectif) ml de ton total.")
        } else if coefficient == 0 {
            effetLigne("minus.circle.fill", WelloTheme.inkSoft, "N'hydrate pas — comptée pour 0 ml.")
        } else if coefficient < 1 {
            effetLigne("drop.fill", WelloTheme.inkSoft,
                       "Hydrate à \(pourcent) % — ≈ \(effectif) ml comptés sur \(ml).")
        } else {
            effetLigne("drop.fill", WelloTheme.accentTexte, "≈ \(effectif) ml comptés.")
        }
    }

    private func effetLigne(_ icon: String, _ teinte: Color, _ texte: LocalizedStringKey) -> some View {
        Label { Text(texte) } icon: { Image(systemName: icon) }
            .font(.system(.footnote, design: .rounded))
            .foregroundStyle(teinte)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Heure

    private var ligneHeure: some View {
        DatePicker(selection: Binding(get: { heure }, set: { heure = $0; heureRéglée = true }),
                   in: plage, displayedComponents: .hourAndMinute) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Heure")
                    .font(.system(.body, design: .rounded))
                    .foregroundStyle(WelloTheme.ink)
                if !corrige {
                    Text("Un verre oublié ? Recule l'heure.")
                        .font(.welloLégendeMini)
                        .foregroundStyle(WelloTheme.inkSoft)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(WelloTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Actions

    private var boutonValider: some View {
        Button(action: valider) {
            Text(corrige ? "Enregistrer" : "Ajouter \(ml) ml")
                .font(.system(.headline, design: .rounded))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(WelloTheme.boutonGradient,
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var boutonSupprimer: some View {
        Button(role: .destructive) {
            if case .correction(let prise) = mode { Task { await store.supprimer(prise) } }
            dismiss()
        } label: {
            Label("Supprimer cette prise", systemImage: "trash")
                .font(.system(.subheadline, design: .rounded).weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    /// Boissons reconnues dans une phrase : toutes à l'heure affichée par la feuille.
    private func ajouter(_ boissons: [BoissonDécrite]) {
        guard case .ajout(let jour) = mode else { return }
        let date = !heureRéglée && Calendar.current.isDateInToday(jour) ? nil : heure
        let prises = boissons.map { ($0.ml, $0.boisson, drinks.coefficient(for: $0.boisson)) }
        Task {
            for (ml, drink, coefficient) in prises {
                await store.log(ml: ml, drink: drink, coefficient: coefficient, date: date)
            }
        }
        dismiss()
    }

    private func valider() {
        let (ml, drink, coefficient, heure) = (ml, drink, coefficient, heure)
        switch mode {
        case .ajout(let jour):
            let maintenant = !heureRéglée && Calendar.current.isDateInToday(jour)
            Task { await store.log(ml: ml, drink: drink, coefficient: coefficient,
                                   date: maintenant ? nil : heure) }
        case .correction(let prise):
            Task { await store.modifier(prise, ml: ml, drink: drink, coefficient: coefficient, date: heure) }
        }
        dismiss()
    }
}

/// Fond d'une pastille sélectionnable (contenance, boisson).
private struct Pastille: ViewModifier {
    let choisie: Bool
    func body(content: Content) -> some View {
        content
            .foregroundStyle(choisie ? .white : WelloTheme.accentTexte)
            .background(choisie ? AnyShapeStyle(WelloTheme.boutonGradient)
                                : AnyShapeStyle(WelloTheme.accent.opacity(0.12)), in: Capsule())
            .contentShape(Capsule())
    }
}

#if DEBUG
#Preview("Ajout — Wello+") {
    let container = PreviewSupport.container()
    return SaisiePriseView(.ajout(jour: .now))
        .environment(PreviewSupport.store(container))
        .environment(PreviewSupport.entitlements(.plus))
        .environment(PreviewSupport.drinkCatalog())
}
#endif
