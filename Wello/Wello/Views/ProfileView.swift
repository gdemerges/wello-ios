import SwiftUI
import SwiftData
import UIKit
import WelloKit

/// Édition du profil : sexe (base EFSA), état physiologique, calculs rénaux, rappels, montants rapides.
struct ProfileView: View {
    @Environment(HydrationStore.self) private var store
    @Environment(\.modelContext) private var modelContext
    @Query private var profils: [UserProfile]
    @Environment(EntitlementStore.self) private var entitlements
    @Environment(DrinkCatalog.self) private var drinks
    @Environment(ThemeStore.self) private var theme
    @State private var paywall = false
    @State private var effacementDemandé: PortéeEffacement?
    @State private var effacementEnCours = false
    @State private var signalement = false
    @State private var transpiration = false
    @State private var urine = false

    private var profil: UserProfile? { profils.first }

    /// Les deux gestes d'effacement, volontairement distincts : repartir d'une page blanche ne
    /// doit pas coûter un onboarding, mais tout rendre (profil compris) doit rester possible.
    private enum PortéeEffacement: Identifiable {
        case historique   // prises + objectifs + caches ; le profil et l'objectif survivent
        case tout         // + le profil → retour au premier lancement
        var id: Self { self }
    }

    /// Aucune télémétrie ne remonte de l'app : ce bouton est le seul chemin par lequel un
    /// problème peut m'être décrit avec l'état technique qui va avec (permissions, fraîcheur des
    /// sources, crashs MetricKit).
    @ViewBuilder
    private var aideSection: some View {
        Section {
            Button {
                signalement = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.bubble.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(WelloTheme.accentTexte)
                        .frame(width: 30, height: 30)
                        .background(WelloTheme.accentDeep.opacity(0.15), in: Circle())
                        .accessibilityHidden(true)
                    Text("Signaler un problème")
                        .font(.system(.body, design: .rounded))
                        .foregroundStyle(WelloTheme.ink)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(WelloTheme.inkSoft.opacity(0.6))
                        .accessibilityHidden(true)
                }
            }
        } header: {
            enTête("Aide")
        } footer: {
            Text("Prépare un rapport technique (version, permissions, incidents) que tu relis avant de l'envoyer. Wello \(DiagnosticService.version).")
                .font(.welloLégendeMini)
        }
        .listRowBackground(WelloTheme.card)
    }

    /// Wello ne garde rien ailleurs que sur l'appareil : l'effacement doit donc être à portée de
    /// main, et pouvoir aller jusqu'aux prises que Wello a écrites dans Santé.
    @ViewBuilder
    private var confidentialitéSection: some View {
        Section {
            ligneEffacement("Effacer mon historique", icon: "clock.arrow.circlepath",
                            portée: .historique)
            ligneEffacement("Tout effacer et repartir de zéro", icon: "trash.fill", portée: .tout)
        } header: {
            enTête("Confidentialité")
        } footer: {
            Text("Wello est 100 % local : rien n'est envoyé sur un serveur, aucun compte. Effacer ton historique garde ton profil et ton objectif du jour ; tout effacer supprime aussi ton profil et te ramène au premier lancement.")
                .font(.welloLégendeMini)
        }
        .listRowBackground(WelloTheme.card)
    }

    private func ligneEffacement(_ titre: LocalizedStringKey, icon: String,
                                 portée: PortéeEffacement) -> some View {
        Button(role: .destructive) {
            effacementDemandé = portée
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(width: 30, height: 30)
                    .background(Color.red.opacity(0.15), in: Circle())
                    .accessibilityHidden(true)
                Text(titre)
                    .font(.system(.body, design: .rounded))
                Spacer()
                if effacementEnCours { ProgressView() }
            }
        }
        .disabled(effacementEnCours)
    }

    /// Efface selon la portée choisie. En « historique », le store recalcule aussitôt l'objectif
    /// du jour (le profil est intact) ; en « tout », l'app retombe sur l'onboarding.
    private func effacer(_ portée: PortéeEffacement, dansSantéAussi: Bool) {
        effacementEnCours = true
        Task {
            switch portée {
            case .historique: await store.effacerHistorique(dansSantéAussi: dansSantéAussi)
            case .tout: await store.effacerToutesLesDonnées(dansSantéAussi: dansSantéAussi)
            }
            effacementEnCours = false
            // String(localized:) : une Announcement prend un String — en littéral nu, elle
            // s'annoncerait en français dans les 7 autres langues.
            AccessibilityNotification.Announcement(
                String(localized: portée == .tout
                       ? "Toutes tes données ont été effacées"
                       : "Ton historique a été effacé")).post()
        }
    }

    /// Sous-titre contextuel de la section Rappels selon le palier et le mode courant.
    /// LocalizedStringKey : en String, ces phrases s'affichaient verbatim (fr) dans les 7 langues.
    private var sousTitreRappels: LocalizedStringKey {
        guard entitlements.isUnlocked(.adaptiveReminders) else {
            return "Rappels à heures fixes. Passe à Wello+ pour des rappels adaptés à tes habitudes."
        }
        switch store.étatRappels.mode {
        case .apprentissage:
            return "On apprend tes habitudes… (rappels classiques en attendant)."
        case .adaptatif:
            if store.journéeRéglée == nil, let f = store.étatRappels.fenêtre {
                return "Rappels intelligents — basés sur tes habitudes. Fenêtre détectée ~\(f.réveilMin / 60)h–\(f.coucherMin / 60)h."
            }
            return "Rappels intelligents — basés sur tes habitudes et ta fenêtre d'éveil."
        case .fixe:
            return "Rappels intelligents — basés sur tes habitudes et ta fenêtre d'éveil."
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                // Signature de l'écran : l'objectif calculé, affiché en tête et recalculé en
                // direct. Le profil n'est pas une liste de préférences mais le panneau de
                // contrôle du calcul — sa sortie reste sous les yeux pendant qu'on ajuste.
                if let breakdown = store.breakdown {
                    Section {
                        CardContainer {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Ton objectif du jour")
                                    .font(.welloEntête)
                                    .foregroundStyle(WelloTheme.ink)
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Text(breakdown.totalML, format: .number)
                                        .font(.system(size: 42, weight: .heavy, design: .rounded))
                                        .foregroundStyle(WelloTheme.accentGradient)
                                        .contentTransition(.numericText(value: Double(breakdown.totalML)))
                                    Text(verbatim: "ml")
                                        .font(.system(.title3, design: .rounded).weight(.semibold))
                                        .foregroundStyle(WelloTheme.inkSoft)
                                }
                                Text("Se recalcule en direct à chaque réglage.")
                                    .font(.welloLégendeMini)
                                    .foregroundStyle(WelloTheme.inkSoft)
                            }
                        }
                        .animation(.snappy, value: breakdown.totalML)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .accessibilityElement(children: .combine)
                    }
                }
                Section {
                    Button {
                        paywall = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(WelloTheme.boutonGradient, in: Circle())
                            Text("Wello+")
                                .font(.system(.body, design: .rounded).weight(.semibold))
                                .foregroundStyle(WelloTheme.ink)
                            Spacer()
                            if entitlements.isUnlocked(.unlimitedHistory) {
                                Text("Actif")
                                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                    .foregroundStyle(WelloTheme.success)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            } else {
                                Text("Essai gratuit 7 j")
                                    .font(.system(.subheadline, design: .rounded))
                                    .foregroundStyle(WelloTheme.inkSoft)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(WelloTheme.inkSoft.opacity(0.6))
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .disabled(entitlements.isUnlocked(.unlimitedHistory))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(entitlements.isUnlocked(.unlimitedHistory) ? "Wello+, actif" : "Wello+, essai gratuit 7 jours")
                    .accessibilityHint(entitlements.isUnlocked(.unlimitedHistory) ? "" : "Ouvre l'offre Wello+")
                    .listRowBackground(fondWelloPlus)
                }
                if let profil {
                    // MARK: — Calcul de ton objectif —
                    Section {
                        Picker(selection: Binding(get: { profil.sexe ?? .homme },
                                                  set: { profil.sexe = $0; profil.updatedAt = .now
                                                         store.demanderRecalcul() })) {
                            Text("Homme").tag(BiologicalSex.homme)
                            Text("Femme").tag(BiologicalSex.femme)
                        } label: {
                            label("Sexe", nil, icon: "person.fill", teinte: WelloTheme.accent)
                        }
                    } header: {
                        enTête("Calcul de ton objectif")
                    } footer: {
                        Text("Fixe ta base d'hydratation selon les apports de référence EFSA (2000 ml homme / 1600 ml femme).")
                            .font(.welloLégendeMini)
                    }
                    .listRowBackground(WelloTheme.card)

                    Section {
                        Picker(selection: Binding(get: { profil.etatPhysio },
                                                  set: { profil.etatPhysio = $0; profil.updatedAt = .now
                                                         store.demanderRecalcul() })) {
                            Text("Aucun").tag(PhysiologicalState.aucun)
                            Text("Enceinte").tag(PhysiologicalState.grossesse)
                            Text("Allaitante").tag(PhysiologicalState.allaitement)
                        } label: {
                            label("État physiologique", nil,
                                  icon: "figure.stand", teinte: .pink)
                        }
                    } footer: {
                        Text("Ajoute l'apport recommandé (EFSA) : +300 ml enceinte, +700 ml allaitante.")
                            .font(.welloLégendeMini)
                    }
                    .listRowBackground(WelloTheme.card)

                    Section {
                        Toggle(isOn: Binding(get: { profil.renalLithiase },
                                             set: { profil.renalLithiase = $0; profil.updatedAt = .now
                                                    store.demanderRecalcul() })) {
                            label("Calculs rénaux (lithiase)", nil, icon: "cross.case.fill", teinte: .purple)
                        }
                        if profil.renalLithiase {
                            Stepper(value: Binding(get: { profil.renalBonusML },
                                                   set: { profil.renalBonusML = $0; profil.updatedAt = .now
                                                          store.demanderRecalcul() }),
                                    in: RecueilUrine.apportsRéglables, step: 100) {
                                label("Apport rénal", "+\(profil.renalBonusML) ml",
                                      icon: "drop.fill", teinte: .purple)
                            }
                            Button { urine = true } label: {
                                HStack {
                                    label("Suivi des urines", nil, icon: "chart.bar.doc.horizontal.fill", teinte: .purple)
                                        .foregroundStyle(WelloTheme.ink)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(WelloTheme.inkSoft.opacity(0.6))
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                    } footer: {
                        Text("Vise un apport plus élevé pour la prévention des calculs. À régler selon avis médical.")
                            .font(.welloLégendeMini)
                    }
                    .listRowBackground(WelloTheme.card)

                    réglageAvancéSection(profil)

                    Section {
                        Button { transpiration = true } label: {
                            HStack {
                                label("Test de transpiration", nil, icon: "figure.run", teinte: .orange)
                                    .foregroundStyle(WelloTheme.ink)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(WelloTheme.inkSoft.opacity(0.6))
                                    .accessibilityHidden(true)
                            }
                        }
                    } header: {
                        enTête("Sport")
                    } footer: {
                        Text("Pèse-toi avant et après une séance pour savoir combien d'eau tu perds, et quoi boire la prochaine fois.")
                            .font(.welloLégendeMini)
                    }
                    .listRowBackground(WelloTheme.card)

                    // MARK: — Rappels —
                    Section {
                        Toggle(isOn: Binding(
                            get: { profil.remindersEnabled },
                            set: { actif in
                                profil.remindersEnabled = actif
                                profil.updatedAt = .now
                                // Désactivation immédiate : on annule les rappels déjà programmés
                                // (sans poser la coupure « pour aujourd'hui », qui bloquerait une
                                // réactivation le jour même).
                                // Réactivation : le recalcul repose aussitôt les rappels.
                                if actif { store.demanderRecalcul() }
                                else { Task { await store.annulerRappelsProgrammés() } }
                            })) {
                            label("Rappels intelligents", nil, icon: "bell.fill", teinte: WelloTheme.accentTexte)
                        }
                        if entitlements.isUnlocked(.adaptiveReminders) {
                            if profil.remindersEnabled {
                                Toggle(isOn: Binding(get: { store.briefingActivé },
                                                     set: { store.briefingActivé = $0 })) {
                                    label("Briefing du matin", nil, icon: "sun.horizon.fill", teinte: .orange)
                                }
                            }
                        } else {
                            ligneDébloquer("Rappels adaptatifs", icon: "sparkles",
                                           teinte: WelloTheme.accentTexte)
                        }
                    } header: {
                        enTête("Rappels")
                    } footer: {
                        Text(sousTitreRappels)
                            .font(.welloLégendeMini)
                    }
                    .listRowBackground(WelloTheme.card)

                    journéeSection

                    // MARK: — Personnalisation —
                    Section {
                        stepperMontant("Bouton 1", get: { profil.quickAdd1 }, set: { profil.quickAdd1 = $0 })
                        stepperMontant("Bouton 2", get: { profil.quickAdd2 }, set: { profil.quickAdd2 = $0 })
                        stepperMontant("Bouton 3", get: { profil.quickAdd3 }, set: { profil.quickAdd3 = $0 })
                    } header: {
                        enTête("Montants rapides")
                    } footer: {
                        Text("Personnalise les 3 boutons d'ajout de l'accueil.")
                            .font(.welloLégendeMini)
                    }
                    .listRowBackground(WelloTheme.card)

                    Section {
                        if entitlements.isUnlocked(.customDrinks) {
                            ForEach(DrinkType.allCases.filter { $0 != .water }, id: \.self) { drink in
                                Stepper(value: Binding(get: { drinks.coefficient(for: drink) },
                                                       set: { drinks.setCoefficient($0, for: drink) }),
                                        in: coefficientRange, step: 0.05) {
                                    HStack(spacing: 12) {
                                        Image(systemName: drink.icon)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(WelloTheme.accent)
                                            .frame(width: 30, height: 30)
                                            .background(WelloTheme.accent.opacity(0.15), in: Circle())
                                        Text(drink.libellé).font(.system(.body, design: .rounded))
                                        Spacer()
                                        Text(drinks.coefficient(for: drink),
                                             format: .number.precision(.fractionLength(0...2)))
                                            .font(.system(.body, design: .rounded).weight(.medium))
                                            .foregroundStyle(drinks.isCustomized(drink) ? WelloTheme.accentTexte : WelloTheme.inkSoft)
                                    }
                                }
                                .swipeActions(edge: .trailing) {
                                    if drinks.isCustomized(drink) {
                                        Button("Réinitialiser") { drinks.reset(drink) }
                                    }
                                }
                            }
                        } else {
                            ligneDébloquer("Boissons personnalisées", icon: "cup.and.saucer.fill",
                                           teinte: WelloTheme.accent)
                        }
                    } header: {
                        enTête("Boissons")
                    } footer: {
                        Text("Coefficient d'hydratation par boisson (eau = 1,0). Ajuste selon ton ressenti ; valeurs indicatives, non médicales.")
                            .font(.welloLégendeMini)
                    }
                    .listRowBackground(WelloTheme.card)

                    themeSection

                    if !store.étatServices.tousOK {
                        Section {
                            diagLigne("Localisation / météo", ok: store.étatServices.météoDisponible,
                                      détailKO: "bonus météo à 0",
                                      détailRéparation: "Active Localisation pour retrouver chaleur ressentie et altitude.")
                            diagLigne("Notifications", ok: store.étatServices.notificationsAutorisées,
                                      détailKO: "rappels indisponibles",
                                      détailRéparation: "Active Notifications pour recevoir rappels, snooze et bilan hebdo.")
                        } header: {
                            enTête("Diagnostic & permissions")
                        } footer: {
                            Text("Wello reste utilisable en saisie manuelle. Les lignes à réparer ouvrent les Réglages iOS.")
                                .font(.welloLégendeMini)
                        }
                        .listRowBackground(WelloTheme.card)
                    }

                    SauvegardeSection()
                    aideSection
                    confidentialitéSection
                }
            }
            .scrollContentBackground(.hidden)
            .welloBackground()
            .navigationTitle("Profil")
            .task { _ = store.profilCourant() }   // garantit l'existence d'un profil
            .sheet(isPresented: $paywall) { PaywallView() }
            .sheet(isPresented: $transpiration) { TranspirationView() }
            .sheet(isPresented: $urine) { UrineView() }
            .sheet(isPresented: $signalement) { SignalementView() }
            // Titre volontairement distinct du libellé de la ligne (« Tout effacer et repartir de
            // zéro ») : deux clés qui ne diffèrent que par la ponctuation finale génèrent le même
            // symbole Swift, et le catalogue de chaînes refuse de compiler.
            .confirmationDialog(effacementDemandé == .tout ? "Repartir de zéro ?"
                                                           : "Effacer ton historique ?",
                                isPresented: Binding(get: { effacementDemandé != nil },
                                                     set: { if !$0 { effacementDemandé = nil } }),
                                titleVisibility: .visible,
                                presenting: effacementDemandé) { portée in
                Button("Effacer dans Wello", role: .destructive) {
                    effacer(portée, dansSantéAussi: false)
                }
                Button("Effacer dans Wello et Santé", role: .destructive) {
                    effacer(portée, dansSantéAussi: true)
                }
                Button("Annuler", role: .cancel) {}
            } message: { portée in
                Text(portée == .tout
                     ? "Ton profil, tes prises et tout ton historique seront supprimés définitivement. Wello repartira au premier lancement. Tes achats Wello+ sont conservés."
                     : "Tes prises et tout ton historique seront supprimés définitivement. Ton profil et ton objectif du jour sont conservés.")
            }
        }
    }

    /// En-tête de section en voix éditoriale (serif), casse préservée — cohérent avec les
    /// en-têtes de carte du reste de l'app, contre le petit capitales gris du Form système.
    private func enTête(_ titre: LocalizedStringKey) -> some View {
        Text(titre)
            .font(.system(.subheadline, design: .serif).weight(.semibold))
            .foregroundStyle(WelloTheme.ink)
            .textCase(nil)
    }

    /// Fond de la ligne Wello+ : bandeau teinté accent tant que l'offre est à prendre,
    /// carte calme une fois l'abonnement actif.
    @ViewBuilder
    private var fondWelloPlus: some View {
        if entitlements.isUnlocked(.unlimitedHistory) {
            WelloTheme.card
        } else {
            LinearGradient(colors: [WelloTheme.accent.opacity(0.18),
                                    WelloTheme.accentDeep.opacity(0.10)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    /// Ligne « fonctionnalité verrouillée » → paywall. Style unique des teasings Wello+
    /// (réglage avancé, rappels adaptatifs, boissons).
    private func ligneDébloquer(_ titre: LocalizedStringKey, icon: String, teinte: Color) -> some View {
        Button {
            paywall = true
        } label: {
            HStack {
                label(titre, nil, icon: icon, teinte: teinte)
                Spacer()
                Text("Débloquer")
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(WelloTheme.inkSoft)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(WelloTheme.inkSoft.opacity(0.6))
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Ouvre l'offre Wello+")
    }

    /// Stepper d'un montant rapide (50–2000 ml, pas de 50).
    private func stepperMontant(_ titre: LocalizedStringKey, get: @escaping () -> Int,
                                set: @escaping (Int) -> Void) -> some View {
        Stepper(value: Binding(get: get, set: { set($0); profil?.updatedAt = .now }),
                in: 50...2000, step: 50) {
            label(titre, "\(get()) ml", icon: "drop.fill", teinte: WelloTheme.accent)
        }
    }

    // MARK: Journée d'éveil

    /// Réveil et coucher : sans réglage, Wello les suppose ou les déduit, ce qui tombe mal pour qui se
    /// couche tard ou travaille en décalé.
    private var journéeSection: some View {
        Section {
            Toggle(isOn: Binding(get: { store.journéeRéglée != nil },
                                 set: { store.réglerJournée($0 ? FenêtreÉveil.réglée(store.fenêtre.minutes) : nil) })) {
                label("Régler mes horaires", nil, icon: "clock.fill", teinte: .indigo)
            }
            if let journée = store.journéeRéglée {
                DatePicker(selection: heure(journée.réveilMin) {
                    store.réglerJournée(.réglée(réveilMin: $0, coucherMin: journée.coucherMin))
                }, in: plage(FenêtreÉveil.réveilsRéglables), displayedComponents: .hourAndMinute) {
                    label("Réveil", nil, icon: "sunrise.fill", teinte: .orange)
                }
                DatePicker(selection: heure(journée.coucherMin) {
                    store.réglerJournée(.réglée(réveilMin: journée.réveilMin, coucherMin: $0))
                }, in: plage(FenêtreÉveil.couchersRéglables(réveilMin: journée.réveilMin)),
                           displayedComponents: .hourAndMinute) {
                    label("Coucher", nil, icon: "moon.fill", teinte: .indigo)
                }
            }
        } header: {
            enTête("Ton rythme")
        } footer: {
            Text(store.journéeRéglée == nil
                 ? "Le plan du jour et les rappels suivent une journée type (\(texteHeure(FenêtreÉveil.défaut.réveilMin)) – \(texteHeure(FenêtreÉveil.défaut.coucherMin))) ou, avec Wello+, ton sommeil et tes habitudes."
                 : "Le plan du jour et les rappels suivent ces horaires. Si tu te couches après minuit, choisis l'heure la plus tardive : les compteurs repartent à zéro à minuit.")
                .font(.welloLégendeMini)
        }
        .listRowBackground(WelloTheme.card)
    }

    private func date(_ minute: Int) -> Date {
        Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now) ?? .now
    }

    private func plage(_ minutes: ClosedRange<Int>) -> ClosedRange<Date> {
        date(minutes.lowerBound)...date(minutes.upperBound)
    }

    private func heure(_ minute: Int, set: @escaping (Int) -> Void) -> Binding<Date> {
        Binding(get: { date(minute) }, set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            set((c.hour ?? 0) * 60 + (c.minute ?? 0))
        })
    }

    private func texteHeure(_ minute: Int) -> String { date(minute).formatted(date: .omitted, time: .shortened) }

    // MARK: Réglage avancé (Wello+)

    /// Section de réglage avancé du calcul : sensibilités effort/chaleur + ajustement manuel.
    /// Débloquée en Wello+ ; sinon teasing vers le paywall.
    @ViewBuilder
    private func réglageAvancéSection(_ profil: UserProfile) -> some View {
        Section {
            if entitlements.isUnlocked(.advancedTuning) {
                multiplicateurStepper("Sensibilité à l'effort", icon: "figure.run",
                                      get: { profil.activitySensitivity },
                                      set: { profil.activitySensitivity = $0 })
                multiplicateurStepper("Sensibilité à la chaleur", icon: "thermometer.sun.fill",
                                      get: { profil.weatherSensitivity },
                                      set: { profil.weatherSensitivity = $0 })
                Stepper(value: bindingCalcul(get: { profil.manualAdjustmentML },
                                             set: { profil.manualAdjustmentML = $0 }),
                        in: -CalculatorTuning.adjustmentLimit...CalculatorTuning.adjustmentLimit, step: 50) {
                    label("Ajustement manuel", ajustementLabel(profil.manualAdjustmentML),
                          icon: "slider.horizontal.3", teinte: WelloTheme.accentTexte)
                }
                Toggle(isOn: Binding(get: { profil.usesBodyWeight },
                                     set: { profil.usesBodyWeight = $0; profil.updatedAt = .now
                                            store.demanderRecalcul() })) {
                    label("Personnaliser selon ma corpulence", nil,
                          icon: "scalemass.fill", teinte: .indigo)
                }
                if profil.usesBodyWeight {
                    Stepper(value: Binding(get: { profil.bodyWeightKg },
                                           set: { profil.bodyWeightKg = $0; profil.updatedAt = .now
                                                  store.demanderRecalcul() }),
                            in: 40...150, step: 1) {
                        label("Poids", "\(Int(profil.bodyWeightKg)) kg",
                              icon: "figure", teinte: .indigo)
                    }
                }
                if profil.réglageAvancéModifié {
                    Button("Réinitialiser le réglage") {
                        profil.activitySensitivity = 1
                        profil.weatherSensitivity = 1
                        profil.manualAdjustmentML = 0
                        profil.updatedAt = .now
                        store.demanderRecalcul()
                    }
                }
            } else {
                ligneDébloquer("Réglage avancé", icon: "slider.horizontal.3",
                               teinte: WelloTheme.accentTexte)
            }
        } header: {
            enTête("Réglage avancé")
        } footer: {
            Text("Ajuste finement ton objectif. Les plafonds de sécurité (4000 ml max) restent appliqués.")
                .font(.welloLégendeMini)
        }
        .listRowBackground(WelloTheme.card)
    }

    /// Stepper d'un multiplicateur de sensibilité (0,5–1,5, pas de 0,1) qui recalcule l'objectif.
    private func multiplicateurStepper(_ titre: LocalizedStringKey, icon: String,
                                       get: @escaping () -> Double,
                                       set: @escaping (Double) -> Void) -> some View {
        Stepper(value: Binding(get: get, set: { nouvelle in
            // Arrondi au dixième pour éviter la dérive en virgule flottante au fil des pas.
            let arrondie = (nouvelle * 10).rounded() / 10
            set(arrondie); profil?.updatedAt = .now
            store.demanderRecalcul()
        }), in: CalculatorTuning.multiplierRange, step: 0.1) {
            label(titre, "×" + get().formatted(.number.precision(.fractionLength(1))),
                  icon: icon, teinte: WelloTheme.accent)
        }
    }

    /// Binding d'un réglage entier qui marque `updatedAt` et recalcule l'objectif à chaque changement.
    private func bindingCalcul(get: @escaping () -> Int, set: @escaping (Int) -> Void) -> Binding<Int> {
        Binding(get: get, set: { set($0); profil?.updatedAt = .now
                                 store.demanderRecalcul() })
    }

    /// Libellé signé de l'ajustement manuel ("+300 ml", "−200 ml", "0 ml").
    private func ajustementLabel(_ ml: Int) -> String {
        ml > 0 ? "+\(ml) ml" : "\(ml) ml"
    }

    /// Ligne de diagnostic réparatrice : état + bouton vers les Réglages si le service manque.
    private func diagLigne(_ titre: LocalizedStringKey, ok: Bool, détailKO: LocalizedStringKey,
                           détailRéparation: LocalizedStringKey) -> some View {
        Button {
            if !ok { ouvrirRéglagesApp() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(ok ? WelloTheme.success : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(titre).font(.system(.body, design: .rounded))
                    Text(ok ? "Actif" : détailRéparation)
                        .font(.welloLégendeMini)
                        .foregroundStyle(WelloTheme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                Text(ok ? "OK" : détailKO)
                    .font(.welloLégendeMini)
                    .foregroundStyle(WelloTheme.inkSoft)
                    .multilineTextAlignment(.trailing)
                if !ok {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(WelloTheme.inkSoft.opacity(0.5))
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(ok)
        .accessibilityHint(ok ? "" : "Ouvre les Réglages de Wello")
    }

    private func ouvrirRéglagesApp() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// Section de choix du thème de couleur (Wello+). `glacier` gratuit ; les autres → paywall si verrouillés.
    private var themeSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(AppTheme.allCases) { t in
                        themeSwatch(t)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        } header: {
            enTête("Thème")
        } footer: {
            Text("Personnalise la couleur de Wello. Inclus dans Wello+ (Glacier reste gratuit).")
                .font(.welloLégendeMini)
        }
        .listRowBackground(WelloTheme.card)
    }

    /// Pastille d'un thème : disque en dégradé d'accent, coché si actif, cadenas si verrouillé.
    private func themeSwatch(_ t: AppTheme) -> some View {
        let verrouillé = !t.estGratuit && !entitlements.isUnlocked(.themes)
        let actif = theme.selected == t
        return Button {
            if verrouillé { paywall = true } else { theme.select(t) }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [Color(hex: t.palette.accent),
                                                      Color(hex: t.palette.accentDeep)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 44, height: 44)
                        .overlay(Circle().strokeBorder(actif ? WelloTheme.ink : .clear, lineWidth: 2.5))
                    if verrouillé {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.3), radius: 1)
                    } else if actif {
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.3), radius: 1)
                    }
                }
                Text(t.libelléLocalisé)
                    .font(.system(.caption, design: .rounded).weight(actif ? .bold : .regular))
                    .foregroundStyle(actif ? WelloTheme.ink : WelloTheme.inkSoft)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Thème \(t.libelléLocalisé)\(verrouillé ? ", verrouillé" : "")\(actif ? ", actif" : "")")
        .accessibilityHint(verrouillé ? "Ouvre l'offre Wello+" : (actif ? "" : "Appliquer ce thème"))
    }

    /// Libellé de ligne avec pastille d'icône colorée et valeur optionnelle.
    /// `LocalizedStringKey` obligatoire : en `String`, les titres s'affichaient verbatim (fr)
    /// dans les 7 autres langues.
    private func label(_ titre: LocalizedStringKey, _ valeur: String?, icon: String, teinte: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(teinte)
                .frame(width: 30, height: 30)
                .background(teinte.opacity(0.15), in: Circle())
            Text(titre).font(.system(.body, design: .rounded))
            if let valeur {
                Spacer()
                Text(valeur)
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(WelloTheme.inkSoft)
            }
        }
    }
}

#if DEBUG
#Preview("Gratuit") {
    let container = PreviewSupport.container()
    return ProfileView()
        .modelContainer(container)
        .environment(PreviewSupport.store(container))
        .environment(PreviewSupport.entitlements(.free))
        .environment(PreviewSupport.drinkCatalog())
        .environment(PreviewSupport.themeStore())
}

#Preview("Wello+") {
    let container = PreviewSupport.container()
    return ProfileView()
        .modelContainer(container)
        .environment(PreviewSupport.store(container))
        .environment(PreviewSupport.entitlements(.plus))
        .environment(PreviewSupport.drinkCatalog())
        .environment(PreviewSupport.themeStore())
}
#endif
