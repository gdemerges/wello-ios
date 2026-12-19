import SwiftUI
import SwiftData
import WelloKit

/// Détail d'un jour : total face à l'objectif et liste des prises, à corriger d'un tap, supprimer par
/// balayage ou compléter d'un verre oublié.
struct DayDetailView: View {
    let date: Date
    @Environment(HydrationStore.self) private var store
    /// Prises du seul jour affiché : le prédicat borne le fetch à ces 24 h (l'écran chargeait
    /// jusqu'ici tout l'historique pour n'en garder qu'une journée).
    @Query private var prises: [HydrationLog]
    @Query private var objectifs: [DailyGoal]
    @State private var afficheAjout = false
    @State private var àCorriger: PriseÀCorriger?

    init(date: Date) {
        self.date = date
        let cal = Calendar.current
        let début = cal.startOfDay(for: date)
        let fin = cal.date(byAdding: .day, value: 1, to: début) ?? début
        _prises = Query(filter: #Predicate<HydrationLog> { $0.loggedAt >= début && $0.loggedAt < fin },
                        sort: \.loggedAt, order: .reverse)
        _objectifs = Query(filter: #Predicate<DailyGoal> { $0.date == début })
    }

    private var total: Int { clampedDayTotal(prises.reduce(0) { $0 + $1.effectiveML }) }

    var body: some View {
        List {
            if let objectif = objectifs.first?.totalML, objectif > 0 {
                Section { résumé(objectif: objectif) }
            }
            Section {
                if prises.isEmpty {
                    Text("Aucune prise ce jour-là.")
                        .font(.welloProseDouce)
                        .foregroundStyle(WelloTheme.inkSoft)
                } else {
                    ForEach(prises) { prise in
                        LignePrise(prise: prise) { àCorriger = PriseÀCorriger(prise: $0) }
                    }
                    .onDelete { indices in
                        let cibles = indices.map { prises[$0] }
                        Task { for c in cibles { await store.supprimer(c) } }
                    }
                }
            } footer: {
                if !prises.isEmpty {
                    Text("Touche une prise pour la corriger, balaie-la pour la supprimer.")
                        .font(.welloLégendeMini)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .welloBackground()
        .navigationTitle(date.formatted(.dateTime.weekday(.wide).day().month()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Ajouter une prise oubliée", systemImage: "plus") { afficheAjout = true }
            }
        }
        .sheet(isPresented: $afficheAjout) { SaisiePriseView(.ajout(jour: date)) }
        .sheet(item: $àCorriger) { SaisiePriseView(.correction($0.prise)) }
    }

    private func résumé(objectif: Int) -> some View {
        let atteint = total >= objectif
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(total)")
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .foregroundStyle(WelloTheme.ink)
                    .contentTransition(.numericText())
                Text("/ \(objectif) ml")
                    .font(.system(.callout, design: .rounded).weight(.medium))
                    .foregroundStyle(WelloTheme.inkSoft)
                Spacer()
                if atteint {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(WelloTheme.success)
                        .accessibilityLabel("Objectif atteint")
                }
            }
            ProgressView(value: min(Double(total) / Double(objectif), 1))
                .tint(atteint ? WelloTheme.success : WelloTheme.accent)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        DayDetailView(date: .now)
            .modelContainer(PreviewSupport.container())
            .environment(PreviewSupport.store(PreviewSupport.container()))
            .environment(PreviewSupport.entitlements(.plus))
            .environment(PreviewSupport.drinkCatalog())
    }
}
#endif
