import SwiftUI

enum WatchRoute: Hashable {
    case new(JarvisMode, String?)
    case existing(String, JarvisMode, String?)
    case projects(JarvisMode)
    case logs
}

struct WatchHomeView: View {
    @EnvironmentObject private var settings: JarvisSettings
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var connectivity: ConnectivityManager
    @State private var path: [WatchRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !settings.isConfigured {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Нет настроек").font(.headline)
                        Text("Открой Jarvis на iPhone и сохрани адрес и токен — они придут сюда.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Запросить с iPhone") { connectivity.requestCredentials() }
                    }
                }

                Section {
                    ForEach(JarvisMode.allCases) { mode in
                        Button {
                            settings.lastMode = mode
                            path.append(mode.mode == .code ? .projects(mode) : .new(mode, nil))
                        } label: {
                            Label(mode.title, systemImage: mode.symbol)
                        }
                    }
                }

                if !model.conversations.isEmpty {
                    Section("Недавние") {
                        ForEach(model.conversations.prefix(8)) { conv in
                            Button {
                                path.append(.existing(conv.id, conv.jarvisMode, conv.project))
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Image(systemName: conv.jarvisMode.symbol).font(.caption2).foregroundStyle(.cyan)
                                        Text(conv.title).font(.footnote).lineLimit(1)
                                    }
                                    if conv.busy {
                                        Text("работает…").font(.caption2).foregroundStyle(.orange)
                                    } else {
                                        Text(conv.lastMessage).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                        }
                    }
                }

                if let error = model.errorText, settings.isConfigured {
                    Text(error).font(.caption2).foregroundStyle(.red)
                }

                Section {
                    Toggle(isOn: $settings.speakReplies) { Label("Озвучка", systemImage: "speaker.wave.2") }
                    Button { path.append(.logs) } label: { Label("Логи", systemImage: "doc.text") }
                }
            }
            .navigationTitle("Джарвис")
            .navigationDestination(for: WatchRoute.self) { route in
                switch route {
                case .new(let mode, let project):
                    WatchChatView(session: model.session(mode: mode, project: project))
                case .existing(let id, let mode, let project):
                    WatchChatView(session: ChatSession(settings: settings, speech: model.speech, mode: mode, project: project, conversationId: id))
                case .projects(let mode):
                    WatchProjectsView(mode: mode) { project in
                        settings.lastProject = project
                        path.append(.new(mode, project))
                    }
                case .logs:
                    WatchLogsView()
                }
            }
            .task { await model.refresh() }
            .onChange(of: settings.isConfigured) { _, configured in
                if configured { Task { await model.refresh() } }
            }
        }
    }
}

struct WatchProjectsView: View {
    let mode: JarvisMode
    let onPick: (String) -> Void
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            if model.projects.isEmpty {
                Text("Нет проектов. Создай проект на iPhone.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(model.projects) { project in
                Button { onPick(project.name) } label: {
                    VStack(alignment: .leading) {
                        Text(project.name)
                        if let commit = project.lastCommit {
                            Text(commit).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
        }
        .navigationTitle(mode.title)
        .task { await model.refresh() }
    }
}

struct WatchLogsView: View {
    @EnvironmentObject private var connectivity: ConnectivityManager

    var body: some View {
        List {
            Button("Отправить на iPhone") { connectivity.sendLogToPhone() }
            Button("Очистить", role: .destructive) { AppLog.clear() }
            Text(String(AppLog.readAll().suffix(3000)))
                .font(.system(size: 9, design: .monospaced))
        }
        .navigationTitle("Логи")
    }
}
