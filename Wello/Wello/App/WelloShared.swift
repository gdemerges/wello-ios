import Foundation
import SwiftData
import WelloKit
import SQLite3

/// Configuration partagée entre l'app et l'extension widget : identifiant d'App Group et
/// fabrique du `ModelContainer` pointant vers un store unique dans le conteneur d'App Group.
/// Effectue une migration unique du store local historique vers l'App Group au premier accès.
enum WelloShared {
    /// Doit correspondre à la capability App Group activée sur l'app ET l'extension widget.
    static let appGroupID = "group.Life.Wello"

    /// Thème de l'app, recopié dans l'App Group : le widget n'a pas accès aux préférences de l'app.
    static var thème: AppTheme {
        get {
            UserDefaults(suiteName: appGroupID)?.string(forKey: "wello.theme")
                .flatMap(AppTheme.init(rawValue:)) ?? .glacier
        }
        set { UserDefaults(suiteName: appGroupID)?.set(newValue.rawValue, forKey: "wello.theme") }
    }

    /// Fenêtre d'éveil apprise par l'app, recopiée pour le plan du jour affiché par le widget.
    static var fenêtre: FenêtreÉveil {
        get {
            guard let v = UserDefaults(suiteName: appGroupID)?.array(forKey: "wello.fenetre") as? [Int],
                  v.count == 2 else { return .défaut }
            return FenêtreÉveil(réveilMin: v[0], coucherMin: v[1])
        }
        set { UserDefaults(suiteName: appGroupID)?.set([newValue.réveilMin, newValue.coucherMin], forKey: "wello.fenetre") }
    }

    /// Store partagé, dans le conteneur d'App Group (lisible/écrivable par les deux cibles).
    /// `nil` quand l'App Group n'est pas résolu (ex. canvas de preview Xcode sans entitlement).
    static var sharedStoreURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("Wello.store")
    }

    /// Store local historique (créé par les versions pré-widget, container par défaut).
    private static var defaultStoreURL: URL {
        URL.applicationSupportDirectory.appendingPathComponent("default.store")
    }

    private static let verrou = NSLock()
    private static var ouvert: ModelContainer?

    /// Conteneur du process. Ouvrir un `ModelContainer` résout l'App Group, contrôle la migration et
    /// ouvre le store SQLite : l'extension widget le refaisait à chaque `getSnapshot`/`getTimeline`,
    /// sous un budget mémoire et temps serré. Une instance unique aussi par correction : deux
    /// conteneurs sur le même fichier se marcheraient dessus. Seule une ouverture **réussie** est
    /// retenue : un repli en mémoire est retenté à l'accès suivant (appareil déverrouillé entre-temps).
    static var partagé: ModelContainer {
        // Dernier recours : en mémoire (l'app reste utilisable, la base n'est pas touchée).
        persistant ?? enMémoire()
    }

    /// Le conteneur du process s'il a pu être ouvert, sinon `nil` (une écriture serait perdue).
    static var persistant: ModelContainer? {
        verrou.lock()
        defer { verrou.unlock() }
        if ouvert == nil { ouvert = ouvrirPersistant() }
        return ouvert
    }

    static func enMémoire() -> ModelContainer {
        try! conteneur(ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// Faux si la base n'a pas pu être ouverte : une écriture serait perdue avec le process.
    static var estPersistant: Bool { persistant != nil }

    /// Ouvre le store partagé, après migration éventuelle du store local. `nil` sans App Group
    /// (canvas de preview Xcode) ou si la base est momentanément inaccessible.
    ///
    /// Un échec d'ouverture n'est pas une corruption : appareil jamais déverrouillé depuis son
    /// démarrage, verrou SQLite, disque plein… Le store n'est écarté (renommé, donc récupérable) que
    /// si SQLite le déclare lui-même corrompu, et jamais depuis une extension.
    private static func ouvrirPersistant() -> ModelContainer? {
        guard let url = sharedStoreURL else { return nil }
        migrerStoreSiNécessaire(storeURL: url)
        if let c = try? conteneur(ModelConfiguration(url: url)) { return c }
        guard Bundle.main.bundleURL.pathExtension != "appex", estCorrompu(url) else { return nil }
        écarterStoreCorrompu(url)
        return try? conteneur(ModelConfiguration(url: url))
    }

    /// Verdict de SQLite sur le fichier : vrai seulement si la corruption est **établie**.
    static func estCorrompu(_ url: URL) -> Bool {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return false }
        var requête: OpaquePointer?
        defer { sqlite3_finalize(requête) }
        func prouvée(_ code: Int32) -> Bool { code == SQLITE_CORRUPT || code == SQLITE_NOTADB }
        let préparation = sqlite3_prepare_v2(db, "PRAGMA quick_check(1)", -1, &requête, nil)
        guard préparation == SQLITE_OK else { return prouvée(préparation) }
        let lecture = sqlite3_step(requête)
        guard lecture == SQLITE_ROW, let texte = sqlite3_column_text(requête, 0) else { return prouvée(lecture) }
        return String(cString: texte) != "ok"
    }

    private static func conteneur(_ config: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(for: UserProfile.self, DailyGoal.self, HydrationLog.self,
                           configurations: config)
    }

    /// Renomme les 3 fichiers SQLite du store fautif en `.corrompu-<epoch>` (conserve les
    /// données pour une éventuelle récupération) afin qu'un store neuf puisse être recréé.
    private static func écarterStoreCorrompu(_ url: URL) {
        let fm = FileManager.default
        let suffixe = ".corrompu-\(Int(Date.now.timeIntervalSince1970))"
        for s in ["", "-wal", "-shm"] {
            let src = URL(fileURLWithPath: url.path + s)
            guard fm.fileExists(atPath: src.path) else { continue }
            try? fm.moveItem(at: src, to: URL(fileURLWithPath: url.path + s + suffixe))
        }
    }

    /// Anciennes copies de la base : store d'avant l'App Group (copié par la migration, jamais retiré) et
    /// stores écartés pour corruption. Elles contiennent l'historique : « effacer » doit les viser aussi.
    static func copiesAnciennes(localURL: URL, partagéURL: URL?) -> [URL] {
        let fm = FileManager.default
        var copies = ["", "-wal", "-shm"].map { URL(fileURLWithPath: localURL.path + $0) }
            .filter { fm.fileExists(atPath: $0.path) }
        if let partagéURL {
            let dossier = partagéURL.deletingLastPathComponent()
            let fichiers = (try? fm.contentsOfDirectory(at: dossier, includingPropertiesForKeys: nil)) ?? []
            copies += fichiers.filter {
                $0.lastPathComponent.hasPrefix(partagéURL.lastPathComponent) && $0.lastPathComponent.contains(".corrompu-")
            }
        }
        return copies
    }

    /// Uniquement sur demande explicite d'effacement : d'ici là, ces copies restent récupérables.
    static func supprimerCopiesAnciennes() {
        for url in copiesAnciennes(localURL: defaultStoreURL, partagéURL: sharedStoreURL) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Copie une seule fois le store local vers l'App Group si ce dernier n'existe pas encore.
    /// Idempotent : ne fait rien une fois le store partagé présent (ou si aucun store local).
    private static func migrerStoreSiNécessaire(storeURL: URL) {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: storeURL.path),
              fm.fileExists(atPath: defaultStoreURL.path) else { return }
        // SQLite tient sur 3 fichiers : .store, -wal, -shm.
        for suffixe in ["", "-wal", "-shm"] {
            let src = URL(fileURLWithPath: defaultStoreURL.path + suffixe)
            let dst = URL(fileURLWithPath: storeURL.path + suffixe)
            if fm.fileExists(atPath: src.path) { try? fm.copyItem(at: src, to: dst) }
        }
    }
}
