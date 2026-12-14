import SwiftUI

struct LogsView: View {
    @EnvironmentObject private var connectivity: ConnectivityManager
    @State private var source: Source = .phone
    @State private var text = ""
    @State private var reports: [URL] = []

    enum Source: String, CaseIterable, Identifiable {
        case phone = "iPhone"
        case watch = "Часы"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Источник", selection: $source) {
                ForEach(Source.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding()

            if !reports.isEmpty, source == .phone {
                Label("Отчётов MetricKit о сбоях: \(reports.count) (Documents/Diagnostics)", systemImage: "ladybug.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
            }
            if source == .watch, text.isEmpty {
                Text("Лог часов ещё не получен. На часах откройте «Логи» → «Отправить на iPhone».")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            }

            ScrollView {
                Text(text.isEmpty ? "—" : text)
                    .font(.system(.caption2, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding()
            }
            .defaultScrollAnchor(.bottom)
        }
        .navigationTitle("Логи")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let url = shareURL {
                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                }
                Menu {
                    Button("Обновить", systemImage: "arrow.clockwise") { reload() }
                    Button("Записать тестовую ошибку", systemImage: "exclamationmark.bubble") {
                        AppLog.error("Тестовая ошибка, созданная вручную из экрана логов")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { reload() }
                    }
                    Button("Очистить лог iPhone", systemImage: "trash", role: .destructive) {
                        AppLog.clear()
                        reload()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear(perform: reload)
        .onChange(of: source) { _, _ in reload() }
        .onChange(of: connectivity.lastWatchLogReceived) { _, _ in reload() }
    }

    private var watchLogURL: URL { AppLog.documentsURL.appendingPathComponent("watch.log") }

    private var shareURL: URL? {
        switch source {
        case .phone: return AppLog.exportSnapshot(named: "iphone.log")
        case .watch: return FileManager.default.fileExists(atPath: watchLogURL.path) ? watchLogURL : nil
        }
    }

    private func reload() {
        reports = DiagnosticsCollector.savedReports()
        switch source {
        case .phone: text = AppLog.readAll()
        case .watch: text = (try? String(contentsOf: watchLogURL, encoding: .utf8)) ?? ""
        }
    }
}
