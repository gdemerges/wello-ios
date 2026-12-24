import Foundation
import OSLog
import WelloKit

/// Tests de transpiration et test en cours. Gardés dans les préférences locales plutôt que dans
/// SwiftData : quelques dizaines d'entrées, inutiles au widget, et la base partagée ne change pas.
@MainActor
@Observable
final class TranspirationStore {
    /// Pesée d'avant, en attendant celle d'après. Persistée : l'app peut être fermée pendant la séance.
    struct TestEnCours: Codable, Equatable {
        var début: Date
        var poidsKg: Double
    }

    /// Du plus récent au plus ancien.
    private(set) var mesures: [MesureTranspiration]
    private(set) var enCours: TestEnCours?
    private let défauts: UserDefaults

    private enum Clés {
        static let mesures = "wello.transpiration.mesures"
        static let enCours = "wello.transpiration.enCours"
        static let illisibles = "wello.transpiration.illisibles"
    }

    init(défauts: UserDefaults = .standard) {
        self.défauts = défauts
        enCours = défauts.data(forKey: Clés.enCours).flatMap { try? JSONDecoder().decode(TestEnCours.self, from: $0) }
        mesures = []
        guard let data = défauts.data(forKey: Clés.mesures) else { return }
        do {
            mesures = try JSONDecoder().decode([MesureTranspiration].self, from: data).sorted { $0.date > $1.date }
        } catch {
            // Mises de côté : le prochain test écraserait sinon des pesées impossibles à refaire.
            défauts.set(data, forKey: Clés.illisibles)
            WelloLog.données.error("tests de transpiration illisibles : \(error.localizedDescription, privacy: .public)")
        }
    }

    var profil: ProfilTranspiration? { ProfilTranspiration(mesures) }

    func commencer(poidsKg: Double, à date: Date = .now) {
        enCours = TestEnCours(début: date, poidsKg: poidsKg)
        persister()
    }

    func abandonner() {
        enCours = nil
        persister()
    }

    /// Enregistre le test et clôt celui en cours.
    func terminer(_ mesure: MesureTranspiration) {
        enCours = nil
        ajouter([mesure])
    }

    func supprimer(_ mesure: MesureTranspiration) {
        mesures.removeAll { $0.id == mesure.id }
        persister()
    }

    /// Une restauration ne remplit pas les préférences sans limite. Même plafond sur Android.
    static let maxRestaurées = 1000

    /// Ajoute les tests d'une sauvegarde : ceux déjà présents restent, puis les plus récents du fichier.
    func fusionner(_ autres: [MesureTranspiration]) {
        let connues = Set(mesures.map(\.id))
        let nouvelles = autres.filter { !connues.contains($0.id) }.sorted { $0.date > $1.date }
        ajouter(Array(nouvelles.prefix(max(0, Self.maxRestaurées - mesures.count))))
    }

    private func ajouter(_ autres: [MesureTranspiration]) {
        var connues = Set(mesures.map(\.id))
        mesures = (mesures + autres.filter { connues.insert($0.id).inserted }).sorted { $0.date > $1.date }
        persister()
    }

    func effacer() {
        mesures = []
        enCours = nil
        for clé in [Clés.mesures, Clés.enCours, Clés.illisibles] { défauts.removeObject(forKey: clé) }
    }

    private func persister() {
        if let data = try? JSONEncoder().encode(mesures) { défauts.set(data, forKey: Clés.mesures) }
        if let enCours, let data = try? JSONEncoder().encode(enCours) {
            défauts.set(data, forKey: Clés.enCours)
        } else {
            défauts.removeObject(forKey: Clés.enCours)
        }
    }
}
