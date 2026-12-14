import SwiftUI
import WatchKit

/// Диалог на часах: ввод голосом/скриблом (TextFieldLink), короткие ответы, озвучка по желанию.
struct WatchChatView: View {
    @StateObject private var session: ChatSession
    @EnvironmentObject private var settings: JarvisSettings
    @EnvironmentObject private var model: AppModel

    init(session: @autoclosure @escaping () -> ChatSession) {
        _session = StateObject(wrappedValue: session())
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if session.messages.isEmpty && !session.isWorking {
                        Text(session.project.map { "Проект \($0). Скажи, что сделать." } ?? "Скажи или напиши, что нужно.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(Array(session.messages.suffix(20).enumerated()), id: \.offset) { _, message in
                        WatchBubble(message: message)
                    }
                    if session.isWorking {
                        HStack(spacing: 6) {
                            ProgressView().frame(width: 18, height: 18)
                            Text(session.progress.last ?? "Думаю…")
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Button(role: .destructive) { session.cancel() } label: { Label("Стоп", systemImage: "stop.fill") }
                            .font(.caption)
                    }
                    if let error = session.errorText {
                        Text(error).font(.caption2).foregroundStyle(.red)
                    }

                    TextFieldLink(
                        prompt: Text(session.mode.mode == .code ? "Что сделать?" : "Спроси Джарвиса"),
                        onSubmit: { text in session.send(text) }
                    ) {
                        Label("Сказать", systemImage: "mic.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(session.isWorking)
                    .id("input")
                }
            }
            .onChange(of: session.messages.count) { _, _ in
                withAnimation { proxy.scrollTo("input", anchor: .bottom) }
            }
            .onAppear { proxy.scrollTo("input", anchor: .bottom) }
        }
        .navigationTitle(session.mode.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    settings.speakReplies.toggle()
                    if !settings.speakReplies { model.speech.stop() }
                } label: {
                    Image(systemName: settings.speakReplies ? "speaker.wave.2.fill" : "speaker.slash")
                }
            }
        }
        .onChange(of: session.isWorking) { old, new in
            if old && !new { WKInterfaceDevice.current().play(session.errorText == nil ? .success : .failure) }
        }
        .task { await session.load() }
        .onDisappear {
            session.detach()
            model.speech.stop()
        }
    }
}

struct WatchBubble: View {
    let message: ChatMessage

    var body: some View {
        Text(message.isUser || message.isError ? message.text : SpeechOutput.speakable(message.text, limit: 1500))
            .font(message.isUser ? .footnote : .body)
            .foregroundStyle(message.isError ? Color.red : Color.primary)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: message.isUser ? .trailing : .leading)
            .background(message.isUser ? Color.cyan.opacity(0.3) : Color.gray.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
    }
}
