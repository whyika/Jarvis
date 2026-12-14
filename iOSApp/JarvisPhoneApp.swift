import SwiftUI
import UIKit

@main
struct JarvisPhoneApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var settings: JarvisSettings
    @StateObject private var model: AppModel
    @StateObject private var connectivity: ConnectivityManager
    private let diagnostics = DiagnosticsCollector()

    init() {
        AppLog.installExceptionHandler()
        let info = Bundle.main.infoDictionary ?? [:]
        AppLog.info("Запуск Jarvis \(Bundle.main.bundleIdentifier ?? "?") v\(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?")), iOS \(UIDevice.current.systemVersion)")
        let settings = JarvisSettings()
        _settings = StateObject(wrappedValue: settings)
        _model = StateObject(wrappedValue: AppModel(settings: settings))
        _connectivity = StateObject(wrappedValue: ConnectivityManager(settings: settings))
        diagnostics.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(model)
                .environmentObject(connectivity)
                .tint(.cyan)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                connectivity.pushCredentials()
                Task { await model.refresh() }
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var settings: JarvisSettings

    var body: some View {
        TabView {
            ChatsView()
                .tabItem { Label("Джарвис", systemImage: "waveform.circle") }
            ProjectsView()
                .tabItem { Label("Проекты", systemImage: "folder") }
            SettingsView()
                .tabItem { Label("Настройки", systemImage: "gearshape") }
                .badge(settings.isConfigured ? 0 : 1)
        }
    }
}
