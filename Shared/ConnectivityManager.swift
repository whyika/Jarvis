import Foundation
import Combine
import WatchConnectivity

/// Передаёт адрес сервера и токен с iPhone на часы (и обратно, если их ввели на часах),
/// а также лог часов на iPhone. Сами запросы к Джарвису часы делают напрямую по сети.
final class ConnectivityManager: NSObject, ObservableObject {
    private enum Key {
        static let type = "type"
        static let typeCredentials = "credentials"
        static let typeRequest = "request"
        static let payload = "payload"
        static let fileKind = "kind"
        static let watchLog = "watch-log"
    }

    @Published private(set) var activation = "не активирована"
    @Published private(set) var isReachable = false
    @Published private(set) var isPaired = false
    @Published private(set) var isCounterpartInstalled = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var lastWatchLogReceived: Date?

    private let settings: JarvisSettings

    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    init(settings: JarvisSettings) {
        self.settings = settings
        super.init()
        settings.onCredentialsChange = { [weak self] in self?.pushCredentials() }
        guard let session else {
            AppLog.warning("WatchConnectivity не поддерживается")
            return
        }
        session.delegate = self
        session.activate()
    }

    /// Отправить настройки собеседнику (applicationContext доставится даже в фоне).
    func pushCredentials() {
        guard let session, session.activationState == .activated else { return }
        #if os(iOS)
        guard session.isPaired, session.isWatchAppInstalled else { return }
        #endif
        let context: [String: Any] = [Key.type: Key.typeCredentials, Key.payload: settings.credentialsDictionary]
        do {
            try session.updateApplicationContext(context)
        } catch {
            report(error, context: "updateApplicationContext")
        }
        if session.isReachable {
            session.sendMessage(context, replyHandler: nil) { [weak self] error in
                self?.report(error, context: "sendMessage")
            }
        }
    }

    /// Часы: попросить iPhone прислать настройки.
    func requestCredentials() {
        guard let session, session.activationState == .activated else { return }
        apply(session.receivedApplicationContext)
        guard session.isReachable else { return }
        session.sendMessage([Key.type: Key.typeRequest], replyHandler: { [weak self] reply in
            self?.apply(reply)
        }, errorHandler: { [weak self] error in
            self?.report(error, context: "Запрос настроек")
        })
    }

    #if os(watchOS)
    func sendLogToPhone() {
        guard let session, session.activationState == .activated else {
            setError("Сессия не активирована")
            return
        }
        guard let url = AppLog.exportSnapshot(named: "watch.log") else {
            setError("Не удалось подготовить лог")
            return
        }
        _ = session.transferFile(url, metadata: [Key.fileKind: Key.watchLog])
        AppLog.info("Лог часов поставлен в очередь на передачу")
    }
    #endif

    private func apply(_ message: [String: Any]) {
        guard (message[Key.type] as? String) == Key.typeCredentials,
              let payload = message[Key.payload] as? [String: Any] else { return }
        DispatchQueue.main.async {
            self.settings.applyRemote(payload)
            self.lastSync = Date()
            self.lastError = nil
        }
    }

    private func refreshStatus(_ session: WCSession) {
        let activation: String
        switch session.activationState {
        case .activated: activation = "активирована"
        case .inactive: activation = "неактивна"
        case .notActivated: activation = "не активирована"
        @unknown default: activation = "неизвестно"
        }
        let reachable = session.isReachable
        #if os(iOS)
        let paired = session.isPaired
        let installed = session.isWatchAppInstalled
        #else
        let paired = true
        let installed = session.isCompanionAppInstalled
        #endif
        DispatchQueue.main.async {
            self.activation = activation
            self.isReachable = reachable
            self.isPaired = paired
            self.isCounterpartInstalled = installed
        }
    }

    private func report(_ error: Error, context: String) {
        AppLog.error(error, context: context)
        setError("\(context): \(error.localizedDescription)")
    }

    private func setError(_ text: String) {
        DispatchQueue.main.async { self.lastError = text }
    }
}

extension ConnectivityManager: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let error { report(error, context: "Активация WCSession") }
        refreshStatus(session)
        guard activationState == .activated else { return }
        #if os(iOS)
        DispatchQueue.main.async { if self.settings.isConfigured { self.pushCredentials() } }
        #else
        DispatchQueue.main.async { self.requestCredentials() }
        #endif
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        refreshStatus(session)
        #if os(watchOS)
        if session.isReachable { DispatchQueue.main.async { self.requestCredentials() } }
        #endif
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        apply(applicationContext)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        apply(message)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        apply(message)
        DispatchQueue.main.async {
            if self.settings.isConfigured {
                replyHandler([Key.type: Key.typeCredentials, Key.payload: self.settings.credentialsDictionary])
            } else {
                replyHandler([:])
            }
        }
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        if let error { report(error, context: "Передача файла") }
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard (file.metadata?[Key.fileKind] as? String) == Key.watchLog else { return }
        let destination = AppLog.documentsURL.appendingPathComponent("watch.log")
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.copyItem(at: file.fileURL, to: destination)
            DispatchQueue.main.async { self.lastWatchLogReceived = Date() }
        } catch {
            report(error, context: "Сохранение лога часов")
        }
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) { refreshStatus(session) }

    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func sessionWatchStateDidChange(_ session: WCSession) {
        refreshStatus(session)
        DispatchQueue.main.async { if self.settings.isConfigured { self.pushCredentials() } }
    }
    #endif

    #if os(watchOS)
    func sessionCompanionAppInstalledDidChange(_ session: WCSession) { refreshStatus(session) }
    #endif
}
