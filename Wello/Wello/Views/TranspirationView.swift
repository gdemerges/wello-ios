import SwiftUI
import SwiftData
import WelloKit

/// Test de transpiration : se peser avant et après une séance, puis savoir quoi boire pour la
/// suivante. Le test et son résultat sont gratuits ; le plan de séance est dans Wello+.
struct TranspirationView: View {
    private enum Feuille: String, Identifiable {
        case avant, après, paywall
        var id: Self { self }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(HydrationStore.self) private var store
    @Environment(EntitlementStore.self) private var entitlements
    @State private var feuille: Feuille?
    @State private var abandon = false

    private var tests: TranspirationStore { store.transpiration }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let profil = tests.profil { résultat(profil) } else { introduction }
                    carteTest
                    if let profil = tests.profil {
                        if entitlements.isUnlocked(.sportPlan) {
                            PlanSéanceCard(profil: profil, prochaine: store.prochaineSéance,
                                           ressentiDuJour: store.ressentiDuJour, poidsKg: store.poidsConnu)
                        } else {
                            PremiumGateCard(bénéfice: "Quoi boire avant, pendant et après ta séance") { feuille = .paywall }
                        }
                    }
                    if !tests.mesures.isEmpty { historique }
                    Text("Estimation à partir de ton poids, pas un avis médical. Ne bois jamais plus que ce que tu transpires. En cas de maladie rénale ou cardiaque, suis les consignes de ton médecin.")
                        .font(.welloLégendeMini)
                        .foregroundStyle(WelloTheme.inkSoft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .welloBackground()
            .navigationTitle("Transpiration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Fermer") { dismiss() } }
            }
            .sheet(item: $feuille) { f in
                switch f {
                case .avant: PeséeAvantView()
                case .après: PeséeAprèsView()
                case .paywall: PaywallView(bénéfice: "Quoi boire avant, pendant et après ta séance")
                }
            }
        }
    }

    // MARK: Résultat

    private func résultat(_ profil: ProfilTranspiration) -> some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 8) {
                Text("Tu transpires environ").font(.welloProseDouce).foregroundStyle(WelloTheme.inkSoft)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Self.litres(profil.tauxMoyenMLh))
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        .foregroundStyle(WelloTheme.ink)
                    Text("L par heure")
                        .font(.system(.title3, design: .rounded).weight(.medium))
                        .foregroundStyle(WelloTheme.inkSoft)
                }
                .accessibilityElement(children: .combine)
                Group {
                    if profil.estFiable {
                        Text("Moyenne de tes \(profil.mesures.count) derniers tests.")
                    } else {
                        Text("Première estimation. À partir de \(ProfilTranspiration.mesuresFiables) tests, par temps frais et chaud, Wello tiendra compte de la chaleur.")
                    }
                }
                .font(.welloProseDouce)
                .foregroundStyle(WelloTheme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                if let constat = tests.mesures.first.flatMap({ Self.constat($0) }) {
                    Label { Text(constat) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                        .font(.welloProseDouce)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static func constat(_ m: MesureTranspiration) -> LocalizedStringKey? {
        switch m.constat {
        case .équilibre: nil
        case .déficit: "Au dernier test, tu as perdu plus de 2 % de ton poids : bois un peu plus pendant l'effort."
        case .excès: "Au dernier test, tu as pris du poids : tu as bu plus que tu n'as transpiré. Bois moins la prochaine fois."
        }
    }

    static func litres(_ ml: Double) -> String {
        (ml / 1000).formatted(.number.precision(.fractionLength(1)))
    }

    // MARK: Test

    private var introduction: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 14) {
                Text("Combien d'eau perds-tu à l'effort ?").font(.welloTitre3).foregroundStyle(WelloTheme.ink)
                Text("D'une personne à l'autre, la transpiration varie du simple au triple. Deux pesées suffisent pour connaître la tienne.")
                    .font(.welloProseDouce).foregroundStyle(WelloTheme.inkSoft)
                étape("scalemass.fill", "Pèse-toi juste avant une séance de 30 min ou plus.")
                étape("figure.run", "Fais ta séance, en retenant ce que tu bois.")
                étape("drop.fill", "Pèse-toi en rentrant : Wello calcule ta perte.")
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func étape(_ icon: String, _ texte: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(WelloTheme.accentTexte)
                .frame(width: 30, height: 30)
                .background(WelloTheme.accent.opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            Text(texte).font(.welloProseDouce).foregroundStyle(WelloTheme.ink)
        }
    }

    @ViewBuilder private var carteTest: some View {
        if let test = tests.enCours {
            CardContainer {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Test en cours").font(.welloEntête).foregroundStyle(WelloTheme.ink)
                    Text("Pesée d'avant : \(Self.kilos(test.poidsKg)) kg, \(test.début.formatted(date: .abbreviated, time: .shortened)). Pèse-toi dès la fin de ta séance.")
                        .font(.welloProseDouce).foregroundStyle(WelloTheme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    BoutonPlein(titre: "Me peser après la séance") { feuille = .après }
                    Button("Abandonner ce test", role: .destructive) { abandon = true }
                        .font(.system(.subheadline, design: .rounded))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .confirmationDialog("Arrêter le test en cours ?", isPresented: $abandon, titleVisibility: .visible) {
                            Button("Abandonner", role: .destructive) { tests.abandonner() }
                            Button("Continuer le test", role: .cancel) {}
                        }
                }
            }
        } else {
            BoutonPlein(titre: tests.mesures.isEmpty ? "Commencer un test" : "Refaire un test") { feuille = .avant }
        }
    }

    static func kilos(_ kg: Double) -> String { kg.formatted(.number.precision(.fractionLength(1))) }

    // MARK: Historique

    private var historique: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tes tests").font(.welloEntête).foregroundStyle(WelloTheme.ink)
                ForEach(tests.mesures) { m in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.date, format: .dateTime.day().month().year())
                                .font(.system(.subheadline, design: .rounded)).foregroundStyle(WelloTheme.ink)
                            Group {
                                if let t = m.ressentiC {
                                    Text("\(m.minutes) min, \(Int(t.rounded())) °C ressentis")
                                } else {
                                    Text("\(m.minutes) min")
                                }
                            }
                            .font(.welloLégendeMini).foregroundStyle(WelloTheme.inkSoft)
                        }
                        Spacer()
                        Text("\(Self.litres(m.tauxMLh)) L/h")
                            .font(.system(.subheadline, design: .rounded).weight(.semibold)).foregroundStyle(WelloTheme.ink)
                        Menu {
                            Button("Supprimer ce test", systemImage: "trash", role: .destructive) { tests.supprimer(m) }
                        } label: {
                            Image(systemName: "ellipsis").foregroundStyle(WelloTheme.inkSoft)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Options du test")
                    }
                }
            }
        }
    }
}

/// Bouton principal, pleine largeur.
private struct BoutonPlein: View {
    let titre: LocalizedStringKey
    let action: () -> Void
    @Environment(\.isEnabled) private var actif

    var body: some View {
        Button(action: action) {
            Text(titre)
                .font(.system(.headline, design: .rounded))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(WelloTheme.boutonGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .opacity(actif ? 1 : 0.45)
        }
        .buttonStyle(.plain)
    }
}

// MARK: Plan de séance

/// Quoi boire avant, pendant et après, pour une durée et une température réglables.
private struct PlanSéanceCard: View {
    let profil: ProfilTranspiration
    let prochaine: SéanceÀVenir?
    let poidsKg: Double
    @State private var minutes: Int
    @State private var ressentiC: Int

    init(profil: ProfilTranspiration, prochaine: SéanceÀVenir?, ressentiDuJour: Double?, poidsKg: Double) {
        self.profil = profil
        self.prochaine = prochaine
        self.poidsKg = poidsKg
        _minutes = State(initialValue: prochaine?.minutes ?? 60)
        _ressentiC = State(initialValue: Int((prochaine?.ressentiC ?? ressentiDuJour ?? 20).rounded()))
    }

    private var plan: PlanSéance {
        PlanSéance(tauxMLh: profil.taux(ressentiC: Double(ressentiC)), minutes: minutes, poidsKg: poidsKg)
    }

    var body: some View {
        let plan = plan
        CardContainer {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Ta prochaine séance").font(.welloEntête).foregroundStyle(WelloTheme.ink)
                    if let prochaine {
                        Text("D'habitude : \(prochaine.date.formatted(.dateTime.weekday(.wide).hour().minute()))")
                            .font(.welloProseDouce).foregroundStyle(WelloTheme.inkSoft)
                    }
                }
                Stepper(value: $minutes, in: PlanSéance.durées, step: 15) {
                    valeur("Durée", "\(minutes) min")
                }
                Stepper(value: $ressentiC, in: -10...45) {
                    valeur("Ressenti", "\(ressentiC) °C")
                }
                Divider()
                ligne("Avant", plan.avantML > 0 ? "\(plan.avantML) ml" : "Rien de plus", "Dans les 2 h qui précèdent")
                if plan.parQuartHeureML > 0 {
                    ligne("Pendant", "\(plan.parQuartHeureML) ml", "Toutes les 15 min, soit \(plan.pendantML) ml à emporter")
                } else {
                    ligne("Pendant", "Selon ta soif", "Séance courte : boire n'est pas nécessaire")
                }
                ligne("Après", plan.aprèsML > 0 ? "\(plan.aprèsML) ml" : "Selon ta soif", "Par petites gorgées, dans les 2 h")
                VStack(alignment: .leading, spacing: 6) {
                    Text("Perte attendue : ≈ \(TranspirationView.litres(Double(plan.perteML))) L. Le plan ne la dépasse jamais.")
                    if !profil.couvre(Double(ressentiC)) {
                        Text("Tu n'as pas encore de test à cette température : le plan est moins sûr.")
                    }
                    if minutes >= PlanSéance.duréeAvecSel {
                        Text("Au-delà de 1 h 30, l'eau seule ne suffit plus : prévois aussi du sel et des glucides.")
                    }
                }
                .font(.welloLégendeMini)
                .foregroundStyle(WelloTheme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func valeur(_ titre: LocalizedStringKey, _ valeur: LocalizedStringKey) -> some View {
        HStack {
            Text(titre).foregroundStyle(WelloTheme.ink)
            Spacer()
            Text(valeur).foregroundStyle(WelloTheme.inkSoft)
        }
        .font(.system(.body, design: .rounded))
    }

    private func ligne(_ titre: LocalizedStringKey, _ valeur: LocalizedStringKey, _ détail: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(titre).font(.system(.body, design: .rounded)).foregroundStyle(WelloTheme.ink)
                Text(détail).font(.welloLégendeMini).foregroundStyle(WelloTheme.inkSoft)
            }
            Spacer()
            Text(valeur).font(.system(.title3, design: .rounded).weight(.semibold)).foregroundStyle(WelloTheme.accentTexte)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Pesées

/// Champ de poids au clavier décimal, virgule ou point acceptés. `nil` tant que la saisie est invalide.
/// Jamais prérempli : un ancien poids validé par réflexe fausserait le test sans que ça se voie.
private struct ChampPoids: View {
    @Binding var kg: Double?
    @State private var texte = ""
    @FocusState private var actif: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("Ton poids").font(.system(.body, design: .rounded)).foregroundStyle(WelloTheme.ink)
                .accessibilityHidden(true)
            TextField(text: $texte, prompt: Text(verbatim: "–")) { EmptyView() }
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
                .foregroundStyle(WelloTheme.ink)
                .focused($actif)
                .accessibilityLabel("Poids en kilos")
                .onAppear { actif = true }
                .onChange(of: texte) { _, t in
                    let v = Double(t.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
                    kg = v.flatMap { MesureTranspiration.poids.contains($0) ? $0 : nil }
                }
            Text("kg").font(.system(.title3, design: .rounded)).foregroundStyle(WelloTheme.inkSoft)
        }
    }
}

private struct PeséeAvantView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(HydrationStore.self) private var store
    @State private var kg: Double?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ChampPoids(kg: $kg)
                } footer: {
                    Text("Passe aux toilettes, puis pèse-toi sans vêtements ou toujours dans la même tenue, au dixième de kilo près.")
                        .font(.welloLégendeMini)
                }
                .listRowBackground(WelloTheme.card)
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .safeAreaInset(edge: .bottom) {
                BoutonPlein(titre: "Commencer le test") {
                    if let kg { store.transpiration.commencer(poidsKg: kg) }
                    dismiss()
                }
                .disabled(kg == nil)
                .padding()
            }
            .welloBackground()
            .navigationTitle("Avant la séance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } } }
        }
    }
}

private struct PeséeAprèsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(HydrationStore.self) private var store
    @State private var kg: Double?
    @State private var minutes = 60
    @State private var bu = 0
    /// Déjà dans le journal depuis la pesée d'avant : seule la différence peut y être ajoutée.
    @State private var déjàNoté = 0
    @State private var urine = 0
    @State private var ressentiC: Int?
    @State private var noter = true
    @State private var duréeRéglée = false
    @State private var problème: MesureTranspiration.Problème?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ChampPoids(kg: $kg)
                } footer: {
                    Text("Sèche-toi avant de te peser, dans la même tenue qu'avant la séance.").font(.welloLégendeMini)
                }
                .listRowBackground(WelloTheme.card)

                Section {
                    Stepper(value: Binding(get: { minutes }, set: { minutes = $0; duréeRéglée = true }), in: 5...600, step: 5) {
                        valeur("Durée de la séance", Text("\(minutes) min"))
                    }
                    Stepper(value: $bu, in: 0...5000, step: 50) { valeur("Bu depuis la pesée", Text("\(bu) ml")) }
                    Stepper(value: $urine, in: 0...2000, step: 50) { valeur("Passage aux toilettes", Text("\(urine) ml")) }
                    Stepper {
                        valeur("Ressenti", ressentiC.map { Text("\($0) °C") } ?? Text("Inconnu"))
                    } onIncrement: { ressentiC = min(45, (ressentiC ?? 19) + 1)
                    } onDecrement: { ressentiC = max(-10, (ressentiC ?? 21) - 1) }
                    if bu > déjàNoté {
                        Toggle(isOn: $noter) {
                            Text("Ajouter \(bu - déjàNoté) ml au journal").font(.system(.body, design: .rounded))
                        }
                    }
                } footer: {
                    Text("La température proposée est le maximum du jour : baisse-la si ta séance était tôt ou tard. Un passage aux toilettes compte pour 300 ml environ.")
                        .font(.welloLégendeMini)
                }
                .listRowBackground(WelloTheme.card)
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .safeAreaInset(edge: .bottom) {
                // Le message reste au-dessus du bouton : dans le formulaire, le clavier le cacherait.
                VStack(spacing: 10) {
                    if let problème {
                        Label { Text(Self.message(problème)) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                            .font(.welloProseDouce)
                            .foregroundStyle(WelloTheme.ink)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(WelloTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.orange, lineWidth: 1.5))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    BoutonPlein(titre: "Voir mon résultat", action: terminer).disabled(kg == nil)
                }
                .padding()
            }
            .welloBackground()
            .navigationTitle("Après la séance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } } }
            .task { await préremplir() }
        }
    }

    private static func message(_ p: MesureTranspiration.Problème) -> LocalizedStringResource {
        switch p {
        case .tropCourte: "Il faut au moins 30 min d'effort : en dessous, la balance n'est pas assez précise."
        case .incohérente: "Ces valeurs donnent une transpiration impossible. Vérifie les deux pesées et ce que tu as bu."
        }
    }

    private func valeur(_ titre: LocalizedStringKey, _ valeur: Text) -> some View {
        HStack {
            Text(titre).foregroundStyle(WelloTheme.ink)
            Spacer()
            valeur.foregroundStyle(WelloTheme.inkSoft)
        }
        .font(.system(.body, design: .rounded))
    }

    private func préremplir() async {
        guard let test = store.transpiration.enCours else { return }
        déjàNoté = store.buDepuis(test.début)
        bu = déjàNoté
        ressentiC = store.ressentiDuJour.map { Int($0.rounded()) }
        minutes = Self.arrondi(Int(Date.now.timeIntervalSince(test.début) / 60))
        // La durée exacte vient de Santé, si la séance y est déjà ; un réglage manuel l'emporte.
        if let mesurée = await store.minutesDeSéance(depuis: test.début), !duréeRéglée { minutes = Self.arrondi(mesurée) }
    }

    private static func arrondi(_ m: Int) -> Int { min(600, max(5, Int((Double(m) / 5).rounded()) * 5)) }

    private func terminer() {
        guard let kg, let test = store.transpiration.enCours else { return }
        let mesure = MesureTranspiration(date: .now, minutes: minutes, avantKg: test.poidsKg, aprèsKg: kg,
                                         buML: bu, urineML: urine, ressentiC: ressentiC.map(Double.init))
        problème = mesure.problème
        if let problème {
            AccessibilityNotification.Announcement(String(localized: Self.message(problème))).post()
            return
        }
        store.transpiration.terminer(mesure)
        let manquant = bu - déjàNoté
        if noter, manquant > 0 { Task { await store.log(ml: manquant) } }
        dismiss()
    }
}

// MARK: Accueil

/// Rappel sur l'accueil, seulement quand il sert : test en cours, séance attendue aujourd'hui.
struct SéanceCard: View {
    let action: () -> Void
    @Environment(HydrationStore.self) private var store
    @Environment(EntitlementStore.self) private var entitlements

    var body: some View {
        TimelineView(.everyMinute) { t in
            if let (titre, détail) = Self.contenu(store, entitlements, t.date) {
                Button(action: action) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "figure.run")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(WelloTheme.accentTexte)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(titre).font(.welloEntête).foregroundStyle(WelloTheme.ink)
                            Text(détail).font(.welloProseDouce).foregroundStyle(WelloTheme.inkSoft)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(WelloTheme.inkSoft.opacity(0.6))
                            .accessibilityHidden(true)
                    }
                    .padding(16)
                    .background(WelloTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .padding(.horizontal)
            }
        }
    }

    static func contenu(_ store: HydrationStore, _ entitlements: EntitlementStore,
                        _ maintenant: Date) -> (LocalizedStringKey, LocalizedStringKey)? {
        if store.transpiration.enCours != nil {
            return ("Test en cours", "Pèse-toi dès la fin de ta séance pour connaître ta transpiration.")
        }
        guard let séance = store.prochaineSéance, Calendar.current.isDate(séance.date, inSameDayAs: maintenant),
              séance.date > maintenant else { return nil }
        guard let profil = store.transpiration.profil else {
            return ("Séance aujourd'hui ?", "Deux pesées suffisent pour savoir combien d'eau tu perds.")
        }
        guard entitlements.isUnlocked(.sportPlan) else { return nil }
        let plan = PlanSéance(tauxMLh: profil.taux(ressentiC: séance.ressentiC), minutes: séance.minutes,
                              poidsKg: store.poidsConnu)
        if plan.parQuartHeureML > 0 {
            return ("Pour ta séance", "\(plan.avantML) ml avant, \(plan.parQuartHeureML) ml toutes les 15 min, \(plan.aprèsML) ml après.")
        }
        return ("Pour ta séance", "\(plan.avantML) ml avant, \(plan.aprèsML) ml après.")
    }
}

#if DEBUG
#Preview {
    let container = PreviewSupport.container()
    return TranspirationView()
        .modelContainer(container)
        .environment(PreviewSupport.store(container))
        .environment(PreviewSupport.entitlements(.plus))
}
#endif
