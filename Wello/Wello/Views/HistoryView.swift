import SwiftUI
import SwiftData
import Charts
import OSLog
import WelloKit

/// Historique : graphe consommé vs objectif, statistiques, et jours détaillables.
struct HistoryView: View {
    @Query(sort: \DailyGoal.date, order: .reverse) private var objectifs: [DailyGoal]
    @Environment(\.modelContext) private var modelContext
    @State private var plage = 7
    /// Jour touché sur le graphe.
    @State private var jourChoisi: Date?
    @Environment(EntitlementStore.self) private var entitlements
    @State private var paywall = false
    @State private var partage: SharePayload?
    @State private var erreurExport: Error?

    var body: some View {
        NavigationStack {
            Group {
                if objectifs.isEmpty {
                    étatVide
                } else {
                    contenu
                }
            }
            .welloBackground()
            .navigationTitle("Historique")
            .toolbar {
                if !objectifs.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            exporter()
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Exporter l'historique")
                    }
                }
            }
            .sheet(isPresented: $paywall) {
                PaywallView(bénéfice: "Garde tout ton historique")
            }
            .sheet(item: $partage, onDismiss: { HydrationExporter.nettoyer() }) { ShareSheet(urls: $0.urls) }
            .alert("Export impossible", isPresented: Binding(
                get: { erreurExport != nil },
                set: { if !$0 { erreurExport = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("La création des fichiers a échoué. Réessaie.")
            }
        }
    }

    /// Génère les deux CSV (prises + jours) et ouvre la feuille de partage. Réservé à Wello+.
    /// L'export est le seul consommateur de l'historique **complet** des prises : on le charge à
    /// la demande (geste rare) plutôt que de tenir une `@Query` non bornée vivante à chaque rendu.
    private func exporter() {
        guard entitlements.isUnlocked(.export) else { paywall = true; return }
        let logs = (try? modelContext.fetch(FetchDescriptor<HydrationLog>())) ?? []
        do {
            let prises = try HydrationExporter.detailFile(logs: logs)
            let jours = try HydrationExporter.summaryFile(goals: objectifs)
            partage = SharePayload(urls: [prises, jours])
        } catch {
            WelloLog.données.error("Export CSV échoué : \(error.localizedDescription, privacy: .public)")
            erreurExport = error
        }
    }

    /// Borne basse de l'historique selon le palier (nil = illimité).
    private var horizon: Date? {
        historyVisibleSince(status: entitlements.status, now: .now)
    }

    /// Objectifs réellement affichables au palier courant.
    private var objectifsVisibles: [DailyGoal] {
        guard let horizon else { return objectifs }
        return objectifs.filter { $0.date >= horizon }
    }

    /// Les `DailyGoal` portent désormais leur propre consommé (`consumedML`, maintenu par le
    /// store à chaque prise) : l'écran ne charge plus une seule `HydrationLog` pour reconstruire
    /// l'agrégat par jour — le coût de rendu ne dépend donc plus de l'ancienneté du compte.
    private var contenu: some View {
        let premium = entitlements.isUnlocked(.unlimitedHistory)
        // Lus une seule fois par rendu : chaque carte les reparcourait, sur tout l'historique.
        let visibles = objectifsVisibles
        let jours = visibles.map(\.totalDaté)
        let révolus = HydrationStats.joursRévolus(jours, aujourdhui: .now)
        return ScrollView {
            LazyVStack(spacing: 16) {
                bilanHebdoCard(jours: jours, révolus: révolus)
                if premium { sélecteurPlage }
                grapheCard(visibles)
                statsCard(jours: jours, révolus: révolus)
                analyseEntrée
                ForEach(visibles) { goal in
                    NavigationLink {
                        DayDetailView(date: goal.date)
                    } label: {
                        carteJour(goal)
                    }
                    .buttonStyle(.plain)
                }
                if !premium && objectifs.count > visibles.count {
                    PremiumGateCard(bénéfice: "Historique complet et illimité") {
                        paywall = true
                    }
                }
            }
            .padding()
        }
    }

    /// Accès aux analyses détaillées. En gratuit, le lien reste actif : il mène à l'aperçu
    /// flouté (AnalyticsView s'auto-verrouille) — montrer ce qu'on rate convertit mieux
    /// qu'une carte cadenas sans image.
    private var analyseEntrée: some View {
        let premium = entitlements.isUnlocked(.analytics)
        return NavigationLink {
            AnalyticsView()
        } label: {
            CardContainer {
                HStack(spacing: 14) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 20))
                        .foregroundStyle(WelloTheme.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Analyses détaillées")
                            .font(.welloEntête)
                            .foregroundStyle(WelloTheme.ink)
                        if premium {
                            Text("Taux d'atteinte, tendance, répartition")
                                .font(.welloProseDouce)
                                .foregroundStyle(WelloTheme.inkSoft)
                        } else {
                            Text("Aperçu — inclus dans Wello+")
                                .font(.welloProseDouce)
                                .foregroundStyle(WelloTheme.inkSoft)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(WelloTheme.inkSoft.opacity(0.6))
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Analyses détaillées")
        .accessibilityHint(premium ? "Ouvre les analyses et tendances" : "Ouvre l'aperçu des analyses")
    }

    // MARK: Sélecteur 7 / 30 jours

    private var sélecteurPlage: some View {
        Picker("Plage", selection: $plage) {
            Text("7 jours").tag(7)
            Text("30 jours").tag(30)
        }
        .pickerStyle(.segmented)
    }

    // MARK: Bilan de la semaine

    /// Carte de synthèse hebdomadaire (gratuite) : jours atteints + tendance + action concrète.
    /// La comparaison n'apparaît qu'avec assez d'historique (gratuit borné à 7 j → pas de delta).
    /// Masquée tant que la seule journée connue est encore en cours : « 0/1 » jugerait un jour inachevé.
    @ViewBuilder
    private func bilanHebdoCard(jours: [DatedTotal], révolus: [DailyTotal]) -> some View {
        if aUnJourRévolu(jours), let bilan = BilanHebdomadaire.calculer(joursRécents: Array(révolus.prefix(14))) {
            CardContainer {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(WelloTheme.accentTexte)
                            .frame(width: 36, height: 36)
                            .background(WelloTheme.accentDeep.opacity(0.14), in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(titreBilanHebdo)
                                .font(.welloEntête)
                                .foregroundStyle(WelloTheme.ink)
                            Text("Moyenne \(litres(bilan.moyenneML)) par jour")
                                .font(.welloProseDouce)
                                .foregroundStyle(WelloTheme.inkSoft)
                        }
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(bilan.joursAtteints)/\(bilan.joursComptés)")
                            .font(.system(.title, design: .rounded).weight(.bold))
                            .foregroundStyle(WelloTheme.ink)
                        Text("objectifs atteints")
                            .font(.welloProseDouce)
                            .foregroundStyle(WelloTheme.inkSoft)
                    }
                    if bilan.aComparaison {
                        tendanceLigne(bilan)
                    } else {
                        Text("On construit encore ton recul pour comparer avec la semaine passée.")
                            .font(.welloProseDouce)
                            .foregroundStyle(WelloTheme.inkSoft)
                    }

                    Label(actionRoutine(bilan), systemImage: "sparkles")
                        .font(.system(.subheadline, design: .rounded).weight(.medium))
                        .foregroundStyle(WelloTheme.accentTexte)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Ligne de tendance vs semaine précédente (flèche + écart en litres, coloré).
    private func tendanceLigne(_ bilan: BilanHebdo) -> some View {
        let (icon, teinte): (String, Color) = switch bilan.tendance {
        case .hausse: ("arrow.up.right", WelloTheme.success)
        case .baisse: ("arrow.down.right", .orange)
        case .stable: ("arrow.right", WelloTheme.inkSoft)
        }
        let signe = bilan.deltaML > 0 ? "+" : (bilan.deltaML < 0 ? "−" : "")
        let texte: LocalizedStringKey = bilan.tendance == .stable
            ? "stable vs semaine passée"
            : "\(signe)\(litres(abs(bilan.deltaML))) vs semaine passée"
        return Label {
            Text(texte).font(.welloProseDouce)
        } icon: {
            Image(systemName: icon)
        }
        .foregroundStyle(teinte)
    }

    private var titreBilanHebdo: LocalizedStringKey {
        let weekday = Calendar.current.component(.weekday, from: .now)
        return (weekday == 1 || weekday == 2) ? "Bilan & cap de la semaine" : "Cette semaine"
    }

    private func actionRoutine(_ bilan: BilanHebdo) -> LocalizedStringKey {
        if bilan.joursComptés >= 5 && bilan.joursAtteints <= 2 {
            return "Action : ajoute un verre fixe au réveil et un autre au goûter."
        }
        if bilan.aComparaison && bilan.tendance == .baisse {
            return "Action : garde les rappels actifs cette semaine, surtout l'après-midi."
        }
        if bilan.joursAtteints >= max(1, bilan.joursComptés - 1) {
            return "Action : conserve la même routine, elle tient bien."
        }
        return "Action : vise d'abord la régularité, pas la perfection."
    }

    // MARK: Graphe

    private struct JourBarre: Identifiable {
        let id: Date
        let date: Date
        let consommé: Int
        let objectif: Int
        var atteint: Bool { objectif > 0 && consommé >= objectif }
        var ratio: Double { objectif > 0 ? Double(consommé) / Double(objectif) : 0 }
    }

    /// Jours calendaires couverts par le graphe, aujourd'hui compris : l'échelle est fixe, un jour
    /// sans donnée laisse un vide et la première barre n'occupe plus toute la largeur.
    private var domaine: ClosedRange<Date> {
        let cal = Calendar.current
        let aujourdhui = cal.startOfDay(for: .now)
        let début = cal.date(byAdding: .day, value: 1 - plage, to: aujourdhui) ?? aujourdhui
        return début...(cal.date(byAdding: .day, value: 1, to: aujourdhui) ?? .now)
    }

    /// `visibles` va du plus récent au plus ancien.
    private func barres(_ visibles: [DailyGoal]) -> [JourBarre] {
        let début = domaine.lowerBound
        return visibles.prefix { $0.date >= début }.map {
            JourBarre(id: $0.date, date: $0.date, consommé: $0.consumedML, objectif: $0.totalML)
        }
        .reversed()   // chronologique pour l'axe X
    }

    private func lecture(_ jour: JourBarre) -> LocalizedStringKey {
        let pourcent = Int((jour.ratio * 100).rounded())
        return jour.atteint
            ? "\(jour.consommé) sur \(jour.objectif) millilitres, \(pourcent) pour cent, objectif atteint"
            : "\(jour.consommé) sur \(jour.objectif) millilitres, \(pourcent) pour cent, objectif non atteint"
    }

    private func grapheCard(_ visibles: [DailyGoal]) -> some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                let barres = self.barres(visibles)
                let choisi = barres.first { b in jourChoisi.map { Calendar.current.isDate($0, inSameDayAs: b.date) } ?? false }
                entêteGraphe(choisi)
                Chart {
                    ForEach(barres) { jour in
                        BarMark(
                            x: .value("Jour", jour.date, unit: .day),
                            y: .value("Atteinte", min(jour.ratio, 1.2))
                        )
                        // Colonne d'eau : dégradé thème (waterTop clair au sommet = ménisque) pour un
                        // jour atteint, même dégradé désaturé pour un jour incomplet → on reconnaît
                        // l'app dans son graphe, et « plein vs pâle » remplace « vert vs bleu ».
                        .foregroundStyle(jour.atteint
                            ? AnyShapeStyle(WelloTheme.waterGradient)
                            : AnyShapeStyle(LinearGradient(colors: [WelloTheme.waterTop.opacity(0.4),
                                                                    WelloTheme.waterBottom.opacity(0.4)],
                                                           startPoint: .top, endPoint: .bottom)))
                        .cornerRadius(4)
                        .opacity(choisi == nil || choisi?.id == jour.id ? 1 : 0.4)
                        .accessibilityLabel(jour.date.formatted(.dateTime.weekday(.wide).day().month()))
                        .accessibilityValue(lecture(jour))
                    }
                    RuleMark(y: .value("Objectif", 1.0))
                        .foregroundStyle(WelloTheme.inkSoft.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        // Ancré à gauche : évite d'être rogné par le bord droit de la carte.
                        .annotation(position: .top, alignment: .leading, spacing: 2) {
                            Text("objectif")
                                .font(.system(.caption2, design: .rounded))
                                .foregroundStyle(WelloTheme.inkSoft)
                        }
                }
                .chartYScale(domain: 0...1.25)
                .chartXScale(domain: domaine)
                .chartXSelection(value: $jourChoisi)
                // Un toucher sélectionne et la sélection reste ; le geste par défaut l'efface au lâcher.
                .chartGesture { graphe in
                    SpatialTapGesture().onEnded { graphe.selectXValue(at: $0.location.x) }
                }
                .chartYAxis(.hidden)
                .chartXAxis {
                    // Semaine : chaque jour nommé sous sa barre. Mois : une date par semaine.
                    if plage == 7 {
                        AxisMarks(values: .stride(by: .day)) {
                            AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
                                .font(.caption2)
                        }
                    } else {
                        AxisMarks(values: .stride(by: .day, count: 7)) {
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                                .font(.caption2)
                        }
                    }
                }
                // Marge de tracé : les étiquettes d'extrémité ne sont plus rognées.
                .chartPlotStyle { $0.padding(.horizontal, 8) }
                .frame(height: 170)
                // Les étiquettes d'axe ne peuvent pas passer à la ligne : au-delà, elles se chevauchent.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            }
        }
    }

    /// Titre du graphe, remplacé par le jour touché : son bilan, et l'accès à ses prises.
    @ViewBuilder
    private func entêteGraphe(_ choisi: JourBarre?) -> some View {
        Group {
            if let choisi {
                NavigationLink {
                    DayDetailView(date: choisi.date)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(choisi.date, format: .dateTime.weekday(.wide).day().month())
                                .font(.welloEntête)
                                .foregroundStyle(WelloTheme.ink)
                            Text("\(choisi.consommé) ml sur \(choisi.objectif), \(Int((choisi.ratio * 100).rounded())) %")
                                .font(.welloProseDouce)
                                .foregroundStyle(WelloTheme.inkSoft)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(WelloTheme.inkSoft.opacity(0.6))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Atteinte de l'objectif")
                        .font(.welloEntête)
                        .foregroundStyle(WelloTheme.ink)
                    Text("Touche une barre pour voir le jour")
                        .font(.welloProseDouce)
                        .foregroundStyle(WelloTheme.inkSoft)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    // MARK: Stats

    private func aUnJourRévolu(_ jours: [DatedTotal]) -> Bool {
        jours.contains { $0.total.reached || !Calendar.current.isDateInToday($0.date) }
    }

    /// `révolus` : journée en cours exclue tant qu'elle est inachevée.
    private func statsCard(jours: [DatedTotal], révolus: [DailyTotal]) -> some View {
        // Bornée à la fenêtre visible : pour un utilisateur gratuit la série est donc plafonnée
        // aux 7 derniers jours (comportement voulu, upsell naturel vers Wello+).
        let série = HydrationStats.currentStreak(jours, aujourdhui: .now)
        return HStack(spacing: 12) {
            statTuile("\(série) j", "série en cours", "water.waves", WelloTheme.accentDeep)
            statTuile("\(litres(HydrationStats.averageConsumed(révolus, lastN: 7)))", "moyenne 7 j", "drop.fill", WelloTheme.accent)
        }
    }

    // Palier « voile » (plat, teinté) : les stats sont du savoir de référence, pas des modules
    // actionnables — elles ne concurrencent plus le graphe (seule carte élevée de l'écran).
    private func statTuile(_ valeur: LocalizedStringKey, _ légende: LocalizedStringKey, _ icon: String, _ teinte: Color) -> some View {
        VoilePanel {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: icon).foregroundStyle(teinte)
                Text(valeur)
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .foregroundStyle(WelloTheme.ink)
                Text(légende)
                    .font(.welloLégendeMini)
                    .foregroundStyle(WelloTheme.inkSoft)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Carte jour

    // Palier « voile » : la liste des jours est un journal de fiches (savoir de référence), pas
    // une pile de modules actionnables. Le graphe et le bilan restent les seules cartes élevées.
    private func carteJour(_ goal: DailyGoal) -> some View {
        let bu = goal.consumedML
        let atteint = bu >= goal.totalML
        let ratio = goal.totalML > 0 ? min(Double(bu) / Double(goal.totalML), 1) : 0

        return VoilePanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(goal.date, format: .dateTime.weekday(.wide).day().month())
                        .font(.welloEntête)
                        .foregroundStyle(WelloTheme.ink)
                    Spacer()
                    if atteint {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(WelloTheme.success)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(WelloTheme.inkSoft.opacity(0.6))
                }

                ProgressView(value: ratio)
                    .tint(atteint ? WelloTheme.success : WelloTheme.accent)

                HStack {
                    Text("Bu : \(bu) ml")
                        .foregroundStyle(atteint ? WelloTheme.success : WelloTheme.inkSoft)
                    Spacer()
                    Text("Objectif : \(goal.totalML) ml")
                        .foregroundStyle(WelloTheme.inkSoft)
                }
                .font(.system(.subheadline, design: .rounded))
            }
        }
    }

    private var étatVide: some View {
        // Un écran vide est une invitation à agir : on esquisse derrière le texte le graphe qui
        // va apparaître (barres fantômes translucides) plutôt qu'un simple aplat gris.
        ZStack {
            grapheFantôme
                .frame(height: 150)
                .padding(.horizontal, 24)
                .accessibilityHidden(true)
            VStack(spacing: 12) {
                Image(systemName: "drop.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(WelloTheme.accent.opacity(0.6))
                Text("Aucun historique pour l'instant")
                    .font(.welloEntête)
                    .foregroundStyle(WelloTheme.ink)
                Text("Tes objectifs quotidiens apparaîtront ici au fil des jours.")
                    .font(.welloProseDouce)
                    .foregroundStyle(WelloTheme.inkSoft)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .background(WelloTheme.canvas.opacity(0.55), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .padding(40)
    }

    /// Barres fantômes (hauteurs fixes, aucune donnée) évoquant le futur graphe.
    private var grapheFantôme: some View {
        HStack(alignment: .bottom, spacing: 10) {
            ForEach([0.4, 0.7, 0.55, 0.9, 0.5, 0.75, 0.65], id: \.self) { h in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(WelloTheme.accent.opacity(0.10))
                    .frame(maxWidth: .infinity)
                    .frame(height: 150 * h)
            }
        }
    }

    private func litres(_ ml: Int) -> String {
        let f = NumberFormatter()
        f.locale = .current
        f.maximumFractionDigits = 1
        return (f.string(from: NSNumber(value: Double(ml) / 1000)) ?? "0") + " L"
    }
}

#if DEBUG
#Preview("Gratuit") {
    HistoryView()
        .modelContainer(PreviewSupport.container())
        .environment(PreviewSupport.entitlements(.free))
}

#Preview("Wello+") {
    HistoryView()
        .modelContainer(PreviewSupport.container())
        .environment(PreviewSupport.entitlements(.plus))
}
#endif
