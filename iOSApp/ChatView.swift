import SwiftUI

/// Экран диалога на iPhone: сообщения, прогресс агента, ввод (клавиатура с диктовкой).
struct ChatView: View {
    @StateObject private var session: ChatSession
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: JarvisSettings
    @State private var draft = ""
    @State private var showProgress = true
    @State private var showDiff = false
    @FocusState private var inputFocused: Bool

    init(session: @autoclosure @escaping () -> ChatSession) {
        _session = StateObject(wrappedValue: session())
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if session.messages.isEmpty && !session.isWorking {
                        EmptyChatHint(mode: session.mode, project: session.project)
                    }
                    ForEach(Array(session.messages.enumerated()), id: \.offset) { _, message in
                        MessageBubble(message: message)
                    }
                    if session.isWorking {
                        WorkingView(progress: session.progress, expanded: $showProgress) { session.cancel() }
                    }
                    if let error = session.errorText {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: session.messages.count) { _, _ in withAnimation { proxy.scrollTo("bottom") } }
            .onChange(of: session.progress) { _, _ in proxy.scrollTo("bottom") }
        }
        .safeAreaInset(edge: .bottom) { inputBar }
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if session.project != nil {
                    Button { showDiff = true } label: { Image(systemName: "doc.text.magnifyingglass") }
                }
                Button {
                    settings.speakReplies.toggle()
                    if !settings.speakReplies { model.speech.stop() }
                } label: {
                    Image(systemName: settings.speakReplies ? "speaker.wave.2.fill" : "speaker.slash")
                }
            }
        }
        .sheet(isPresented: $showDiff) {
            if let project = session.project {
                NavigationStack { ProjectDetailView(projectName: project, showsStartButtons: false) }
            }
        }
        .task { await session.load() }
        .onDisappear {
            session.detach()
            Task { await model.refresh() }
        }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(session.mode.mode == .code ? "Что сделать в проекте?" : "Спроси Джарвиса…", text: $draft, axis: .vertical)
                .lineLimit(1...6)
                .focused($inputFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
            Button {
                session.send(draft)
                draft = ""
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
            }
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.isWorking)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct EmptyChatHint: View {
    let mode: JarvisMode
    let project: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(mode.title, systemImage: mode.symbol).font(.title3.bold())
            if let project {
                Text("Проект: \(project). Опиши задачу словами — агент сам изменит код, закоммитит и коротко отчитается.")
            } else {
                Text("Пиши или диктуй (микрофон на клавиатуре). Диалог сохраняется на сервере и виден на часах.")
            }
        }
        .foregroundStyle(.secondary)
        .padding(.vertical, 24)
    }
}

struct MessageBubble: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            if message.isUser { Spacer(minLength: 40) }
            Group {
                if message.isUser || message.isError {
                    Text(message.text)
                } else {
                    Text(markdown(message.text))
                }
            }
            .textSelection(.enabled)
            .padding(10)
            .background(background, in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(message.isError ? Color.red : Color.primary)
            if !message.isUser { Spacer(minLength: 20) }
        }
        .contextMenu {
            Button { UIPasteboard.general.string = message.text } label: { Label("Скопировать", systemImage: "doc.on.doc") }
        }
    }

    private var background: Color {
        if message.isUser { return .cyan.opacity(0.25) }
        if message.isError { return .red.opacity(0.12) }
        return Color(.secondarySystemBackground)
    }

    private func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

struct WorkingView: View {
    let progress: [String]
    @Binding var expanded: Bool
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                ProgressView()
                Text(progress.last ?? "Думаю…").font(.footnote).lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                if !progress.isEmpty {
                    Button { expanded.toggle() } label: { Image(systemName: expanded ? "chevron.up" : "chevron.down") }
                }
                Button(role: .destructive, action: onCancel) { Image(systemName: "stop.circle") }
            }
            if expanded && progress.count > 1 {
                ForEach(Array(progress.suffix(12).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(10)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
