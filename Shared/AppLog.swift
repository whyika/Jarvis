import Foundation
import os

/// Логирование ошибок и событий.
///
/// * Пишет в системный журнал (`os.Logger`) — виден в Console.app, если когда-нибудь появится Mac.
/// * Дублирует в файл `Documents/app.log` (с ротацией), который можно открыть прямо в приложении,
///   поделиться им, или забрать на Windows через Apple Devices / iTunes → «Файлы».
/// * Лог часов можно переслать на iPhone кнопкой в приложении на часах (`watch.log`).
enum AppLog {
    enum Level: String {
        case debug = "DEBUG"
        case info = "INFO"
        case warning = "WARN"
        case error = "ERROR"

        var osType: OSLogType {
            switch self {
            case .debug: return .debug
            case .info: return .info
            case .warning: return .default
            case .error: return .error
            }
        }
    }

    static let maxFileSize = 256 * 1024
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "WatchBridgeCounter", category: "app")
    private static let queue = DispatchQueue(label: "AppLog.file", qos: .utility)
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var fileURL: URL { documentsURL.appendingPathComponent("app.log") }
    static var rotatedFileURL: URL { documentsURL.appendingPathComponent("app.1.log") }

    static func debug(_ message: String, file: String = #fileID, line: Int = #line) {
        write(.debug, message, file: file, line: line)
    }

    static func info(_ message: String, file: String = #fileID, line: Int = #line) {
        write(.info, message, file: file, line: line)
    }

    static func warning(_ message: String, file: String = #fileID, line: Int = #line) {
        write(.warning, message, file: file, line: line)
    }

    static func error(_ message: String, file: String = #fileID, line: Int = #line) {
        write(.error, message, file: file, line: line)
    }

    static func error(_ error: Error, context: String, file: String = #fileID, line: Int = #line) {
        let ns = error as NSError
        write(.error, "\(context): \(ns.localizedDescription) [\(ns.domain) \(ns.code)]", file: file, line: line)
    }

    static func write(_ level: Level, _ message: String, file: String, line: Int) {
        let source = "\(file):\(line)"
        logger.log(level: level.osType, "[\(source, privacy: .public)] \(message, privacy: .public)")
        let text = "\(formatter.string(from: Date())) \(level.rawValue) [\(source)] \(message)\n"
        queue.async { append(text) }
    }

    /// Ловим необработанные Objective-C исключения (Swift-краши сюда не попадают —
    /// для них на iPhone есть MetricKit, см. `DiagnosticsCollector`).
    static func installExceptionHandler() {
        NSSetUncaughtExceptionHandler { exception in
            let text = "\(AppLog.formatter.string(from: Date())) FATAL uncaught exception \(exception.name.rawValue): \(exception.reason ?? "-")\n\(exception.callStackSymbols.joined(separator: "\n"))\n"
            // Синхронно: процесс сейчас завершится.
            AppLog.append(text)
        }
    }

    static func readAll() -> String {
        queue.sync {
            let old = (try? String(contentsOf: rotatedFileURL, encoding: .utf8)) ?? ""
            let current = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
            return old + current
        }
    }

    static func clear() {
        queue.sync {
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.removeItem(at: rotatedFileURL)
        }
        info("Лог очищен")
    }

    /// Копия лога одним файлом (для передачи с часов на iPhone и для «Поделиться»).
    static func exportSnapshot(named name: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try readAll().write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            logger.error("export failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func append(_ text: String) {
        let fm = FileManager.default
        let data = Data(text.utf8)
        if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
           let size = attrs[.size] as? Int, size > maxFileSize {
            try? fm.removeItem(at: rotatedFileURL)
            try? fm.moveItem(at: fileURL, to: rotatedFileURL)
        }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
