import SwiftUI
import SwiftData
import OSLog
import WelloKit

/// Mode calculs rénaux : mesurer ses urines sur 24 h, savoir si l'on boit assez, et le montrer à son
/// médecin. Le recueil et son conseil sont gratuits ; le rapport PDF est dans Wello+.
struct UrineView: View {
    private enum Feuille: String, Identifiable {
        case passage, paywall
        var id: Self { self }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(HydrationStore.self) private var store
    @Environment(EntitlementStore.self) private var entitlements
    @Query private var profils: [UserProfile]
    @State private var feuille: Feuille?
    @State private var abandon = false
    @State private var problème: RecueilUrine.Problème?

    private var urine: UrineStore { store.urine }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let dernier = urine.recueils.first { résultat(dernier) } else { introduction }
                    carteRecueil
                    carteCible
                    if entitlements.isUnlocked(.medicalReport) {
                        RapportCard(apportML: profils.first.flatMap { $0.renalLithiase ? $0.renalBonusML : nil })
                    } else {
                        PremiumGateCard(bénéfice: "Rapport PDF pour ton médecin") { feuille = .paywall }
                    }
                    if !urine.recueils.isEmpty { historique }
                    Text("Repère personnel, pas un avis médical. Si tu dois limiter tes boissons (maladie rénale ou cardiaque), suis les consignes de ton médecin. Douleur vive, fièvre ou sang dans les urines : consulte sans attendre.")
                        .font(.welloLégendeMini)
                        .foregroundStyle(WelloTheme.inkSoft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .welloBackground()
            .navigationTitle("Suivi des urines")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Fermer") { dismiss() } }
            }
            .sheet(item: $feuille) { f in
                switch f {
                case .passage: PassageView(début: urine.enCours?.début ?? .now).presentationDetents([.medium, .large])
                case .paywall: PaywallView(bénéfice: "Rapport PDF pour ton médecin")
                }
            }
        }
    }

    // MARK: Résultat

    private func résultat(_ r: RecueilUrine) -> some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 8) {
                Text("Tes urines sur 24 h").font(.welloProseDouce).foregroundStyle(WelloTheme.inkSoft)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(r.volume24hML, format: .number)
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        .foregroundStyle(WelloTheme.ink)
                    Text(verbatim: "ml")
                        .font(.system(.title3, design: .rounded).weight(.medium))
                        .foregroundStyle(WelloTheme.inkSoft)
                }
                .accessibilityElement(children: .combine)
                Text("Cible : \(urine.cibleML) ml par 24 h").font(.welloProseDouce).foregroundStyle(WelloTheme.inkSoft)
                let conseil = ConseilUrine(r, cibleML: urine.cibleML)
                Text(Self.texte(conseil))
                    .font(.welloProse)
                    .foregroundStyle(conseil == .atteint ? WelloTheme.success : WelloTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                if let profil = profils.first, profil.renalLithiase, let apport = Self.apport(conseil) {
                    if profil.renalBonusML != r.apport {
                        Text("L'apport rénal a changé depuis : refais un recueil pour vérifier.")
                            .font(.welloProseDouce).foregroundStyle(WelloTheme.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Button("Passer l'apport rénal à +\(apport) ml") {
                            profil.renalBonusML = apport
                            profil.updatedAt = .now
                            store.demanderRecalcul()
                        }
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .foregroundStyle(WelloTheme.accentTexte)
                        .frame(minHeight: 44)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static func texte(_ c: ConseilUrine) -> LocalizedStringKey {
        switch c {
        case .atteint: "Ta cible est atteinte. Continue comme ça."
        case .tenirObjectif: "Sous ta cible, mais tu avais aussi bu moins que ton objectif. Commence par le tenir, puis refais un recueil."
        case .augmenter: "Sous ta cible, alors que tu avais bu ce qu'il fallait. Vois avec ton médecin pour augmenter l'apport rénal."
        case .avisMédical: "Sous ta cible, avec un apport rénal déjà au maximum. Parles-en à ton médecin."
        case .réduire: "Bien au-dessus de ta cible : boire autant n'est pas nécessaire. Vois avec ton médecin pour réduire l'apport rénal."
        case .boireMoins: "Bien au-dessus de ta cible : boire autant n'est pas nécessaire."
        }
    }

    private static func apport(_ c: ConseilUrine) -> Int? {
        switch c {
        case .augmenter(let ml), .réduire(let ml): ml
        default: nil
        }
    }

    // MARK: Recueil

    private var introduction: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 14) {
                Text("Bois-tu assez pour tes reins ?").font(.welloTitre3).foregroundStyle(WelloTheme.ink)
                Text("Contre les calculs, ce qui compte est le volume d'urine, pas seulement ce que tu bois. Mesure-le pendant 24 heures.")
                    .font(.welloProseDouce).foregroundStyle(WelloTheme.inkSoft)
                étape("sunrise.fill", "Au réveil, va aux toilettes sans rien mesurer, puis commence ici.")
                étape("ruler.fill", "Mesure ensuite chaque passage dans un verre gradué, nuit comprise, et note-le.")
                étape("checkmark", "Le lendemain au réveil, note le premier passage, puis termine.")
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

    @ViewBuilder private var carteRecueil: some View {
        if let recueil = urine.enCours {
            CardContainer {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Recueil en cours").font(.welloEntête).foregroundStyle(WelloTheme.ink)
                    Text("\(recueil.totalML) ml depuis : \(recueil.début.formatted(date: .abbreviated, time: .shortened))")
                        .font(.welloProseDouce).foregroundStyle(WelloTheme.inkSoft)
                    ForEach(Array(recueil.passages.enumerated()), id: \.offset) { i, p in
                        HStack {
                            Text(p.date, format: .dateTime.weekday().hour().minute()).foregroundStyle(WelloTheme.inkSoft)
                            Spacer()
                            Text("\(p.ml) ml").foregroundStyle(WelloTheme.ink)
                            Button {
                                problème = nil
                                urine.supprimer(passage: i)
                            } label: {
                                Image(systemName: "trash").foregroundStyle(WelloTheme.inkSoft).frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Supprimer ce passage")
                        }
                        .font(.system(.subheadline, design: .rounded))
                    }
                    BoutonPlein(titre: "Noter un passage") { problème = nil; feuille = .passage }
                        .disabled(recueil.passages.count >= RecueilUrine.passagesMax)
                    if let problème {
                        Label { Text(Self.message(problème)) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                            .font(.welloProseDouce)
                            .foregroundStyle(WelloTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Terminer le recueil", action: terminer)
                        .font(.system(.body, design: .rounded).weight(.semibold))
                        .foregroundStyle(WelloTheme.accentTexte)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .disabled(recueil.passages.isEmpty)
                    Text("Un passage oublié fausse le résultat : dans ce cas, recommence un autre jour.")
                        .font(.welloLégendeMini).foregroundStyle(WelloTheme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Abandonner ce recueil", role: .destructive) { abandon = true }
                        .font(.system(.subheadline, design: .rounded))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .confirmationDialog("Arrêter le recueil en cours ?", isPresented: $abandon, titleVisibility: .visible) {
                            Button("Abandonner", role: .destructive) { problème = nil; urine.abandonner() }
                            Button("Continuer le recueil", role: .cancel) {}
                        }
                }
            }
        } else {
            BoutonPlein(titre: urine.recueils.isEmpty ? "Commencer un recueil" : "Refaire un recueil") { urine.commencer() }
        }
    }

    private func terminer() {
        problème = store.terminerRecueil()
        if let problème { AccessibilityNotification.Announcement(String(localized: Self.message(problème))).post() }
    }

    private static func message(_ p: RecueilUrine.Problème) -> LocalizedStringResource {
        switch p {
        case .tropCourt: "Le dernier passage doit être noté environ 24 h après le début. Continue encore un peu."
        case .trou: "Aucun passage n'est noté autour de 24 h : le résultat serait faux. Recommence un autre jour."
        case .incohérent: "Ces volumes ne sont pas plausibles. Vérifie les passages notés."
        }
    }

    // MARK: Cible et historique

    private var carteCible: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 8) {
                Stepper(value: Binding(get: { urine.cibleML }, set: { urine.cibleML = $0 }),
                        in: RecueilUrine.ciblesRéglables, step: 100) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cible d'urine par 24 h").font(.system(.body, design: .rounded)).foregroundStyle(WelloTheme.ink)
                        Text("\(urine.cibleML) ml").font(.welloProseDouce).foregroundStyle(WelloTheme.accentTexte)
                    }
                }
                Text("Les urologues européens recommandent plus de 2,5 L. Si ton médecin t'a donné une autre valeur, choisis la sienne.")
                    .font(.welloLégendeMini).foregroundStyle(WelloTheme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var historique: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tes recueils").font(.welloEntête).foregroundStyle(WelloTheme.ink)
                ForEach(urine.recueils) { r in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.début, format: .dateTime.day().month().year())
                                .font(.system(.subheadline, design: .rounded)).foregroundStyle(WelloTheme.ink)
                            Text("Bu : \(r.bu24hML) ml").font(.welloLégendeMini).foregroundStyle(WelloTheme.inkSoft)
                        }
                        Spacer()
                        Text("\(r.volume24hML) ml")
                            .font(.system(.subheadline, design: .rounded).weight(.semibold)).foregroundStyle(WelloTheme.ink)
                        Menu {
                            Button("Supprimer ce recueil", systemImage: "trash", role: .destructive) { urine.supprimer(r) }
                        } label: {
                            Image(systemName: "ellipsis").foregroundStyle(WelloTheme.inkSoft).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Options du recueil")
                    }
                }
            }
        }
    }
}

/// Volume et heure d'un passage. L'heure se corrige : la nuit, on note souvent le lendemain.
private struct PassageView: View {
    let début: Date
    @Environment(\.dismiss) private var dismiss
    @Environment(HydrationStore.self) private var store
    @State private var ml = 300
    @State private var date = Date.now

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $ml, in: 25...1500, step: 25) {
                        HStack {
                            Text("Volume").foregroundStyle(WelloTheme.ink)
                            Spacer()
                            Text("\(ml) ml").foregroundStyle(WelloTheme.accentTexte).fontWeight(.semibold)
                        }
                        .font(.system(.body, design: .rounded))
                    }
                    DatePicker("Heure", selection: $date, in: début...max(début, .now))
                        .font(.system(.body, design: .rounded))
                }
                .listRowBackground(WelloTheme.card)
            }
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .bottom) {
                BoutonPlein(titre: "Noter \(ml) ml") {
                    store.urine.noter(ml: ml, à: date)
                    dismiss()
                }
                .padding()
            }
            .welloBackground()
            .navigationTitle("Noter un passage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } } }
        }
    }
}

private struct RapportCard: View {
    let apportML: Int?
    @Environment(HydrationStore.self) private var store
    @State private var jours = RapportRénal.périodes[0]
    @State private var partage: SharePayload?
    @State private var échec = false

    var body: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Text("Rapport PDF pour ton médecin").font(.welloEntête).foregroundStyle(WelloTheme.ink)
                Picker("Période", selection: $jours) {
                    ForEach(RapportRénal.périodes, id: \.self) { Text("\($0) jours").tag($0) }
                }
                .pickerStyle(.segmented)
                BoutonPlein(titre: "Créer le PDF", action: créer)
                Text("Tes recueils et tes boissons de la période. C'est toi qui choisis à qui l'envoyer.")
                    .font(.welloLégendeMini).foregroundStyle(WelloTheme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(item: $partage, onDismiss: { HydrationExporter.nettoyer() }) { ShareSheet(urls: $0.urls) }
        .alert("Rapport impossible", isPresented: $échec) {
            Button("OK", role: .cancel) {}
        } message: { Text("La création du fichier a échoué. Réessaie.") }
    }

    private func créer() {
        do {
            partage = SharePayload(urls: [try RapportPDF.créer(store.rapportRénal(jours: jours), cibleML: store.urine.cibleML,
                                                               apportML: apportML)])
        } catch {
            WelloLog.données.error("rapport échoué : \(error.localizedDescription, privacy: .public)")
            échec = true
        }
    }
}

/// Rappel sur l'accueil pendant un recueil : c'est de là qu'on note chaque passage.
struct RecueilCard: View {
    let action: () -> Void
    @Environment(HydrationStore.self) private var store

    var body: some View {
        if let recueil = store.urine.enCours {
            Button(action: action) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "cross.case.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.purple)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Recueil d'urine en cours").font(.welloEntête).foregroundStyle(WelloTheme.ink)
                        Text("\(recueil.totalML) ml notés. Mesure chaque passage pendant 24 h.")
                            .font(.welloProseDouce).foregroundStyle(WelloTheme.inkSoft)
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
                .background(Color.purple.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .padding(.horizontal)
        }
    }
}

#if DEBUG
#Preview {
    let container = PreviewSupport.container()
    return UrineView()
        .modelContainer(container)
        .environment(PreviewSupport.store(container))
        .environment(PreviewSupport.entitlements(.plus))
}
#endif
