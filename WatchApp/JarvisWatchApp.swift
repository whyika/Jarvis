import SwiftUI
import WatchKit

@main
struct JarvisWatchApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var settings: JarvisSettings
    @StateObject private var model: AppModel
    @StateObject private var connectivity: ConnectivityManager

    init() {
        AppLog.installExceptionHandler()
        AppLog.info("Запуск Jarvis на часах \(Bundle.main.bundleIdentifier ?? "?"), watchOS \(WKInterfaceDevice.current().systemVersion)")
        let settings = JarvisSettings()
        _settings = StateObject(wrappedValue: settings)
        _model = StateObject(wrappedValue: AppModel(settings: settings))
        _connectivity = StateObject(wrappedValue: ConnectivityManager(settings: settings))
    }

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environmentObject(settings)
                .environmentObject(model)
                .environmentObject(connectivity)
                .tint(.cyan)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                connectivity.requestCredentials()
                Task { await model.refresh() }
            }
        }
    }
}
