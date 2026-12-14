import SwiftUI

/// Список диалогов + создание нового в одном из четырёх режимов.
struct ChatsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: JarvisSettings
    @State private var path: [Route] = []
    @State private var showNew = false

    enum Route: Hashable {
        case existing(ConversationSummary)
        case new(JarvisMode, String?)

        func hash(into hasher: inout Hasher) {
            switch self {
            case .existing(let c): hasher.combine("e"); hasher.combine(c.id)
            case .new(let m, let p): hasher.combine("n"); hasher.combine(m); hasher.combine(p)
            }
        }

        static func == (a: Route, b: Route) -> Bool {
            switch (a, b) {
            case (.existing(let x), .existing(let y)): return x.id == y.id
            case (.new(let m1, let p1), .new(let m2, let p2)): return m1 == m2 && p1 == p2
            default: return false
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !settings.isConfigured {
                    Section {
                        Label("Укажи адрес сервера и токен во вкладке «Настройки»", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                Section("Быстрый старт") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(JarvisMode.allCases) { mode in
                            Button {
                                settings.lastMode = mode
                                if mode.mode == .code {
                                    showNew = true
                                } else {
                                    path.append(.new(mode, nil))
                                }
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: mode.symbol).font(.title2)
                                    Text(mode.title).font(.footnote.weight(.medium))
                                }
                                .frame(maxWidth: .infinity, minHeight: 64)
                                .background(.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Диалоги") {
                    if model.conversations.isEmpty {
                        Text(model.isLoading ? "Загрузка…" : "Пока пусто").foregroundStyle(.secondary)
                    }
                    ForEach(model.conversations) { conv in
                        NavigationLink(value: Route.existing(conv)) {
                            ConversationRow(conversation: conv)
                        }
                    }
                    .onDelete { indexSet in
                        let items = indexSet.map { model.conversations[$0] }
                        Task { for item in items { await model.delete(item) } }
                    }
                }

                if let error = model.errorText {
                    Section { Text(error).foregroundStyle(.red).font(.footnote) }
                }
            }
            .navigationTitle("Джарвис")
            .refreshable { await model.refresh() }
            .task { await model.refresh() }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .existing(let conv):
                    ChatView(session: model.session(for: conv))
                case .new(let mode, let project):
                    ChatView(session: model.session(mode: mode, project: project))
                }
            }
            .sheet(isPresented: $showNew) {
                ProjectPicker(mode: settings.lastMode) { project in
                    showNew = false
                    settings.lastProject = project
                    path.append(.new(settings.lastMode, project))
                }
            }
        }
    }
}

struct ConversationRow: View {
    let conversation: ConversationSummary

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: conversation.jarvisMode.symbol)
                .foregroundStyle(.cyan)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(conversation.title).font(.headline).lineLimit(1)
                    if conversation.busy { ProgressView().controlSize(.mini) }
                }
                Text(conversation.project.map { "\(conversation.jarvisMode.title) · \($0)" } ?? conversation.jarvisMode.title)
                    .font(.caption).foregroundStyle(.secondary)
                Text(conversation.lastMessage).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }
}

/// Выбор проекта для режима вайбкодинга.
struct ProjectPicker: View {
    let mode: JarvisMode
    let onPick: (String) -> Void
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showCreate = false

    var body: some View {
        NavigationStack {
            List {
                if model.projects.isEmpty {
                    Text("Нет проектов. Создай новый или склонируй из GitHub.").foregroundStyle(.secondary)
                }
                ForEach(model.projects) { project in
                    Button { onPick(project.name) } label: { ProjectRow(project: project) }
                        .buttonStyle(.plain)
                }
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button { showCreate = true } label: { Image(systemName: "plus") } }
            }
            .sheet(isPresented: $showCreate) { NewProjectView() }
            .task { await model.refresh() }
        }
    }
}
