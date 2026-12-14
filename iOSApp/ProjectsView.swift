import SwiftUI

/// Проекты на сервере: список, создание/клонирование, изменения (diff), pull/push.
struct ProjectsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showCreate = false

    var body: some View {
        NavigationStack {
            List {
                if model.projects.isEmpty {
                    Text(model.isLoading ? "Загрузка…" : "Нет проектов. Нажми «+», чтобы создать или склонировать.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.projects) { project in
                    NavigationLink(value: project.name) { ProjectRow(project: project) }
                }
                if let error = model.errorText {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("Проекты")
            .navigationDestination(for: String.self) { name in
                ProjectDetailView(projectName: name, showsStartButtons: true)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showCreate = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showCreate) { NewProjectView() }
            .refreshable { await model.refresh() }
            .task { await model.refresh() }
        }
    }
}

struct ProjectRow: View {
    let project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Image(systemName: "folder.fill").foregroundStyle(.cyan)
                Text(project.name).font(.headline)
                if project.dirty {
                    Text("изменения").font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.orange.opacity(0.2), in: Capsule())
                }
            }
            if let commit = project.lastCommit {
                Text(commit).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let remote = project.remote {
                Text(remote).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}

struct NewProjectView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var git = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("имя-проекта", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: { Text("Имя папки") } footer: { Text("Латиница, цифры, «-», «_», «.»") }
                Section {
                    TextField("https://github.com/user/repo.git", text: $git)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: { Text("Клонировать из git (необязательно)") } footer: {
                    Text("Пусто — создать пустой репозиторий. Для приватных репозиториев на сервере должен быть настроен доступ к GitHub.")
                }
                if let error = model.errorText, busy == false {
                    Section { Text(error).foregroundStyle(.red).font(.footnote) }
                }
            }
            .navigationTitle("Новый проект")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView()
                    } else {
                        Button("Создать") {
                            busy = true
                            Task {
                                let trimmedGit = git.trimmingCharacters(in: .whitespacesAndNewlines)
                                let ok = await model.createProject(name: name.trimmingCharacters(in: .whitespaces), git: trimmedGit.isEmpty ? nil : trimmedGit)
                                busy = false
                                if ok { dismiss() }
                            }
                        }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }
}

struct ProjectDetailView: View {
    let projectName: String
    let showsStartButtons: Bool
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: JarvisSettings
    @State private var diff: ProjectDiff?
    @State private var error: String?
    @State private var gitOutput: String?
    @State private var busy = false
    @State private var startMode: JarvisMode?

    var body: some View {
        List {
            if showsStartButtons {
                Section("Вайбкодить") {
                    ForEach([JarvisMode.claudeCode, .codexCode]) { mode in
                        Button { startMode = mode } label: { Label(mode.title, systemImage: mode.symbol) }
                    }
                }
            }
            Section("Git") {
                HStack {
                    Button("Pull") { gitAction("pull") }
                    Spacer()
                    Button("Push") { gitAction("push") }
                }
                .buttonStyle(.bordered)
                .disabled(busy)
                if let gitOutput {
                    Text(gitOutput).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            if let diff {
                if !diff.status.isEmpty {
                    Section("Не закоммичено") { CodeText(diff.status) }
                }
                Section("История") { CodeText(diff.log) }
                if !diff.uncommitted.isEmpty {
                    Section("Незакоммиченный diff") { DiffText(diff.uncommitted) }
                }
                Section("Последний коммит") { DiffText(diff.lastCommit) }
            } else if let error {
                Text(error).foregroundStyle(.red)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(projectName)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .navigationDestination(item: $startMode) { mode in
            ChatView(session: model.session(mode: mode, project: projectName))
        }
    }

    private func load() async {
        do {
            diff = try await model.api.diff(project: projectName)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func gitAction(_ action: String) {
        busy = true
        Task {
            do {
                let result = try await model.api.git(project: projectName, action: action)
                gitOutput = (result.ok ? "✅ " : "❌ ") + (result.output.isEmpty ? action : result.output)
            } catch {
                gitOutput = "❌ \(error.localizedDescription)"
            }
            busy = false
            await load()
        }
    }
}

struct CodeText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        ScrollView(.horizontal) {
            Text(text).font(.caption.monospaced()).textSelection(.enabled).fixedSize()
        }
    }
}

/// Diff с подсветкой добавленных/удалённых строк.
struct DiffText: View {
    let lines: [String]
    init(_ text: String) { lines = text.components(separatedBy: "\n").prefix(1500).map { $0 } }

    var body: some View {
        ScrollView(.horizontal) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : line)
                        .font(.caption2.monospaced())
                        .foregroundStyle(color(line))
                        .fixedSize()
                }
            }
        }
    }

    private func color(_ line: String) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return .secondary }
        if line.hasPrefix("+") { return .green }
        if line.hasPrefix("-") { return .red }
        if line.hasPrefix("@@") { return .cyan }
        return .primary
    }
}
