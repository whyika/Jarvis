import Foundation
import MetricKit

/// Сохраняет отчёты MetricKit (сбои, зависания, чрезмерное потребление CPU/диска)
/// в Documents/Diagnostics/*.json. Система доставляет их при следующем запуске приложения.
/// Работает без платного аккаунта и без сторонних сервисов.
final class DiagnosticsCollector: NSObject, MXMetricManagerSubscriber {
    static var directory: URL {
        AppLog.documentsURL.appendingPathComponent("Diagnostics", isDirectory: true)
    }

    func start() {
        MXMetricManager.shared.add(self)
        // Отчёты, пришедшие пока подписчика не было.
        let pending = MXMetricManager.shared.pastDiagnosticPayloads
        if !pending.isEmpty { save(pending) }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        save(payloads)
    }

    private func save(_ payloads: [MXDiagnosticPayload]) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            for payload in payloads {
                let name = "diagnostic-\(Int(payload.timeStampEnd.timeIntervalSince1970)).json"
                try payload.jsonRepresentation().write(to: Self.directory.appendingPathComponent(name), options: .atomic)
                let crashes = payload.crashDiagnostics?.count ?? 0
                let hangs = payload.hangDiagnostics?.count ?? 0
                AppLog.error("MetricKit: получен отчёт \(name): сбоев=\(crashes), зависаний=\(hangs)")
            }
        } catch {
            AppLog.error(error, context: "Сохранение отчёта MetricKit")
        }
    }

    static func savedReports() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
