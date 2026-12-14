import Foundation
import Combine
import Security

/// Адрес сервера, токен и предпочтения. Токен хранится в Keychain.
/// iPhone — источник истины: настройки уходят на часы через WatchConnectivity.
final class JarvisSettings: ObservableObject {
    static let defaultServerURL = ""

    private enum Key {
        static let serverURL = "serverURL"
        static let speakReplies = "speakReplies"
        static let lastMode = "lastMode"
        static let lastProject = "lastProject"
        static let token = "jarvis.token"
    }

    private let defaults = UserDefaults.standard

    @Published var serverURL: String { didSet { defaults.set(serverURL, forKey: Key.serverURL); changed() } }
    @Published var token: String { didSet { Keychain.set(token, for: Key.token); changed() } }
    /// Озвучивать ответы (на часах — по умолчанию да, на iPhone — нет).
    @Published var speakReplies: Bool { didSet { defaults.set(speakReplies, forKey: Key.speakReplies) } }
    @Published var lastMode: JarvisMode { didSet { defaults.set(lastMode.rawValue, forKey: Key.lastMode) } }
    @Published var lastProject: String? { didSet { defaults.set(lastProject, forKey: Key.lastProject) } }

    /// Вызывается при изменении адреса или токена (для синхронизации на часы).
    var onCredentialsChange: (() -> Void)?
    private var applyingRemote = false

    init() {
        serverURL = defaults.string(forKey: Key.serverURL) ?? Self.defaultServerURL
        token = Keychain.get(Key.token) ?? ""
        #if os(watchOS)
        speakReplies = defaults.object(forKey: Key.speakReplies) as? Bool ?? true
        #else
        speakReplies = defaults.object(forKey: Key.speakReplies) as? Bool ?? false
        #endif
        lastMode = JarvisMode(rawValue: defaults.string(forKey: Key.lastMode) ?? "") ?? .gptChat
        lastProject = defaults.string(forKey: Key.lastProject)
    }

    var isConfigured: Bool {
        URL(string: serverURL)?.host != nil && !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var credentialsDictionary: [String: Any] {
        ["serverURL": serverURL, "token": token]
    }

    /// Применить настройки, пришедшие с другого устройства.
    func applyRemote(_ dict: [String: Any]) {
        guard let url = dict["serverURL"] as? String, let token = dict["token"] as? String else { return }
        guard url != serverURL || token != self.token else { return }
        applyingRemote = true
        serverURL = url
        self.token = token
        applyingRemote = false
        AppLog.info("Получены настройки сервера с другого устройства")
    }

    private func changed() {
        if !applyingRemote { onCredentialsChange?() }
    }
}

enum Keychain {
    private static let service = "Jarvis"

    static func set(_ value: String, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess { AppLog.warning("Keychain: не удалось сохранить (\(status))") }
    }

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
