import Foundation
import OSLog
import WelloKit

/// Recueils d'urine et recueil en cours, dans les préférences locales comme `TranspirationStore`.
@MainActor
@Observable
final class UrineStore {
    /// Persisté : un recueil dure une journée, l'app sera fermée entre-temps.
    struct RecueilEnCours: Codable, Equatable {
        var début: Date
        /// Du plus ancien au plus récent.
        var passages: [RecueilUrine.Passage] = []

        var totalML: Int { passages.reduce(0) { $0 + $1.ml } }
    }

    /// Du plus récent au plus ancien.
    private(set) var recueils: [RecueilUrine]
    private(set) var enCours: RecueilEnCours?
    /// Volume visé par 24 h.
    var cibleML: Int {
        didSet { défauts.set(cibleML, forKey: Clés.cible) }
    }
    private let défauts: UserDefaults

    private enum Clés {
        static let recueils = "wello.urine.recueils"
        static let enCours = "wello.urine.enCours"
        static let cible = "wello.urine.cible"
        static let illisibles = "wello.urine.illisibles"
    }

    init(défauts: UserDefaults = .standard) {
        self.défauts = défauts
        let bornes = RecueilUrine.ciblesRéglables
        cibleML = (défauts.object(forKey: Clés.cible) as? Int).map { min(max($0, bornes.lowerBound), bornes.upperBound) }
            ?? RecueilUrine.cibleParDéfaut
        enCours = défauts.data(forKey: Clés.enCours).flatMap { try? JSONDecoder().decode(RecueilEnCours.self, from: $0) }
        recueils = []
        guard let data = défauts.data(forKey: Clés.recueils) else { return }
        do {
            recueils = try JSONDecoder().decode([RecueilUrine].self, from: data).sorted { $0.fin > $1.fin }
        } catch {
            // Mis de côté : le prochain recueil écraserait sinon des mesures impossibles à refaire.
            défauts.set(data, forKey: Clés.illisibles)
            WelloLog.données.error("recueils d'urine illisibles : \(error.localizedDescription, privacy: .public)")
        }
    }

    func commencer(à date: Date = .now) {
        enCours = RecueilEnCours(début: date)
        persister()
    }

    func abandonner() {
        enCours = nil
        persister()
    }

    /// Sans effet hors d'un recueil, ou une fois le nombre de passages plausible atteint.
    func noter(ml: Int, à date: Date = .now) {
        guard var r = enCours, r.passages.count < RecueilUrine.passagesMax else { return }
        r.passages.append(.init(date: max(date, r.début), ml: ml))
        r.passages.sort { $0.date < $1.date }
        enCours = r
        persister()
    }

    func supprimer(passage index: Int) {
        guard enCours?.passages.indices.contains(index) == true else { return }
        enCours?.passages.remove(at: index)
        persister()
    }

    /// Enregistre le recueil et clôt celui en cours.
    func terminer(_ recueil: RecueilUrine) {
        enCours = nil
        ajouter([recueil])
    }

    func supprimer(_ recueil: RecueilUrine) {
        recueils.removeAll { $0.id == recueil.id }
        persister()
    }

    /// Une restauration ne remplit pas les préférences sans limite. Même plafond sur Android.
    static let maxRestaurés = 300

    /// Ajoute ceux d'une sauvegarde : ceux déjà présents restent, puis les plus récents du fichier.
    func fusionner(_ autres: [RecueilUrine]) {
        let connus = Set(recueils.map(\.id))
        let nouveaux = autres.filter { !connus.contains($0.id) }.sorted { $0.fin > $1.fin }
        ajouter(Array(nouveaux.prefix(max(0, Self.maxRestaurés - recueils.count))))
    }

    private func ajouter(_ autres: [RecueilUrine]) {
        var connus = Set(recueils.map(\.id))
        recueils = (recueils + autres.filter { connus.insert($0.id).inserted }).sorted { $0.fin > $1.fin }
        persister()
    }

    /// La cible est un réglage : elle ne part qu'avec le profil.
    func effacer(cibleComprise: Bool) {
        recueils = []
        enCours = nil
        for clé in [Clés.recueils, Clés.enCours, Clés.illisibles] { défauts.removeObject(forKey: clé) }
        if cibleComprise {
            cibleML = RecueilUrine.cibleParDéfaut
            défauts.removeObject(forKey: Clés.cible)
        }
    }

    private func persister() {
        if let data = try? JSONEncoder().encode(recueils) { défauts.set(data, forKey: Clés.recueils) }
        if let enCours, let data = try? JSONEncoder().encode(enCours) {
            défauts.set(data, forKey: Clés.enCours)
        } else {
            défauts.removeObject(forKey: Clés.enCours)
        }
    }
}
