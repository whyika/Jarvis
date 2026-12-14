import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: JarvisSettings
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var connectivity: ConnectivityManager
    @State private var checking = false
    @State private var tokenDraft = ""
    @State private var urlDraft = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://…", text: $urlDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField("Токен (JARVIS_TOKEN)", text: $tokenDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Сохранить и проверить") {
                        settings.serverURL = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        settings.token = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        check()
                    }
                    .disabled(urlDraft.isEmpty || tokenDraft.isEmpty)
                } header: { Text("Сервер") } footer: {
                    Text("Токен лежит на сервере в ~/.jarvis/jarvis.env. Адрес и токен автоматически передаются на часы.")
                }

                Section("Состояние сервера") {
                    if checking {
                        ProgressView()
                    } else if let status = model.status {
                        LabeledContent("Сервер", value: status.server)
                        LabeledContent("Codex", value: status.codex.version ?? "не установлен")
                        LabeledContent("Вход ChatGPT", value: status.codex.ok ? "✅" : "❌ codex login")
                        LabeledContent("Claude Code", value: status.claude.version ?? "не установлен")
                        LabeledContent("Токен Claude", value: status.claude.tokenConfigured ? "✅" : "❌ claude setup-token")
                        LabeledContent("Задачи", value: "выполняется \(status.running), в очереди \(status.queued)")
                    } else if let error = model.errorText {
                        Text(error).foregroundStyle(.red)
                    }
                    Button("Проверить") { check() }
                }

                Section("Голос") {
                    Toggle("Озвучивать ответы на iPhone", isOn: $settings.speakReplies)
                    Text("На часах озвучка включается отдельно — кнопкой динамика в диалоге.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Apple Watch") {
                    LabeledContent("Сессия", value: connectivity.activation)
                    LabeledContent("Часы сопряжены", value: connectivity.isPaired ? "да" : "нет")
                    LabeledContent("Приложение на часах", value: connectivity.isCounterpartInstalled ? "установлено" : "нет")
                    LabeledContent("Часы на связи", value: connectivity.isReachable ? "да" : "нет")
                    Button("Отправить настройки на часы") { connectivity.pushCredentials() }
                    if let error = connectivity.lastError {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }

                Section {
                    NavigationLink("Логи") { LogsView() }
                }
            }
            .navigationTitle("Настройки")
            .onAppear {
                urlDraft = settings.serverURL
                tokenDraft = settings.token
                if settings.isConfigured && model.status == nil { check() }
            }
        }
    }

    private func check() {
        checking = true
        Task {
            await model.refreshStatus()
            checking = false
            await model.refresh()
        }
    }
}
