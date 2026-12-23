import Foundation
import OSLog
import WatchConnectivity
import WelloKit

/// Pont WatchConnectivity côté Watch : reçoit le mirroir d'état (`applicationContext`) et envoie
/// les prises (`transferUserInfo`, file à livraison garantie même iPhone injoignable).
///
/// `@unchecked Sendable` : `WCSession` est thread-safe ; l'état mutable (`onSnapshot`,
/// `onActivation`) est fixé une fois au démarrage, avant `activer()`.
final class WatchConnectivityClient: NSObject, @unchecked Sendable {
    /// Journal dédié : Console.app (catégorie `watch-sync-watch`) pour suivre l'envoi des prises
    /// et la réception des snapshots au runtime.
    private static let log = Logger(subsystem: "Life.Wello", category: "watch-sync-watch")

    /// Branché par le `WatchStore` : appelé à chaque snapshot reçu de l'iPhone.
    var onSnapshot: (@Sendable (WatchSyncSnapshot) -> Void)?

    /// Appelé une fois la session active : un envoi antérieur a été perdu.
    var onActivation: (@Sendable () -> Void)?

    private let session: WCSession?

    override init() {
        session = WCSession.isSupported() ? .default : nil
        super.init()
    }

    /// À appeler une fois les rappels branchés, sinon le mirroir déjà déposé par l'iPhone est perdu.
    func activer() {
        session?.delegate = self
        session?.activate()
    }

    /// Envoie une prise à l'iPhone. Double canal : `transferUserInfo` (file garantie, survit au
    /// hors-ligne) **et** `sendMessage` instantané quand l'iPhone est joignable (latence ~nulle,
    /// fiable même en simulateur). La déduplication par `watchUUID` côté iPhone rend la double
    /// livraison inoffensive.
    func envoyer(_ prise: PriseWatch) {
        envoyer(prise.dictionnaire(), journal: "prise id=\(prise.id.uuidString)")
    }

    /// Prévient l'iPhone qu'une prise déjà envoyée est annulée (mêmes canaux).
    func envoyer(_ annulation: AnnulationWatch) {
        envoyer(annulation.dictionnaire(), journal: "annulation id=\(annulation.id.uuidString)")
    }

    private func envoyer(_ dict: [String: Any], journal: String) {
        guard let session else {
            Self.log.error("envoi impossible : WCSession non supportée")
            return
        }
        session.transferUserInfo(dict)
        let reachable = session.isReachable
        if reachable {
            session.sendMessage(dict, replyHandler: nil) { error in
                Self.log.error("sendMessage échec : \(error.localizedDescription, privacy: .public)")
            }
        }
        Self.log.notice(
            "envoi \(journal, privacy: .public) via transferUserInfo\(reachable ? "+message" : "") reachable=\(reachable)")
    }
}

extension WatchConnectivityClient: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                 error: Error?) {
        Self.log.notice("activation=\(state.rawValue) reachable=\(session.isReachable)")
        if let error { Self.log.error("activation en erreur : \(error.localizedDescription, privacy: .public)") }
        // Au démarrage, l'iPhone a peut-être déjà déposé un applicationContext : le consommer.
        let ctx = session.receivedApplicationContext
        if let snap = WatchSyncSnapshot(dictionnaire: ctx) {
            Self.log.notice("snapshot initial appliqué")
            onSnapshot?(snap)
        }
        if state == .activated { onActivation?() }
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let snap = WatchSyncSnapshot(dictionnaire: context) else {
            Self.log.error("applicationContext reçu illisible")
            return
        }
        Self.log.notice("snapshot reçu (acquittés=\(snap.acquittés.count))")
        onSnapshot?(snap)
    }
}
