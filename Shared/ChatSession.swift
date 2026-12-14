import Foundation
import Combine

/// Один открытый диалог: история, отправка, ожидание ответа (long-poll), прогресс агента.
@MainActor
final class ChatSession: ObservableObject {
    @Published private(set) var conversationId: String?
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var progress: [String] = []
    @Published private(set) var isWorking = false
    @Published private(set) var activeJobId: String?
    @Published var errorText: String?

    let mode: JarvisMode
    let project: String?
    private let settings: JarvisSettings
    private let speech: SpeechOutput?
    private let source: String
    private var pollTask: Task<Void, Never>?

    var title: String { project.map { "\(mode.title) · \($0)" } ?? mode.title }

    init(settings: JarvisSettings, speech: SpeechOutput?, mode: JarvisMode, project: String?, conversationId: String? = nil) {
        self.settings = settings
        self.speech = speech
        self.mode = mode
        self.project = project
        self.conversationId = conversationId
        #if os(watchOS)
        source = "watch"
        #else
        source = "phone"
        #endif
    }

    private var api: JarvisAPI { JarvisAPI(settings: settings) }

    /// Подтянуть историю существующего диалога и продолжить ожидание незавершённой задачи.
    func load() async {
        guard let id = conversationId else { return }
        do {
            let conv = try await api.conversation(id)
            messages = conv.messages
            if let job = conv.activeJobId, pollTask == nil {
                startPolling(job)
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isWorking else { return }
        errorText = nil
        speech?.stop()
        messages.append(ChatMessage(role: "user", text: text, at: nil, jobId: nil, source: source))
        isWorking = true
        progress = []

        #if os(watchOS)
        let brief = true
        #else
        let brief = false
        #endif

        let body = SendRequest(
            conversationId: conversationId,
            engine: conversationId == nil ? mode.engine : nil,
            mode: conversationId == nil ? mode.mode : nil,
            project: conversationId == nil ? project : nil,
            text: text,
            brief: brief,
            source: source
        )
        Task {
            do {
                let response = try await api.send(body)
                conversationId = response.conversationId
                startPolling(response.jobId)
            } catch {
                isWorking = false
                errorText = error.localizedDescription
                AppLog.error(error, context: "Отправка")
            }
        }
    }

    /// Прекратить ожидание (экран закрыт). Задача на сервере продолжит работу.
    func detach() {
        pollTask?.cancel()
        pollTask = nil
    }

    func cancel() {
        guard let job = activeJobId else { return }
        Task { _ = try? await api.cancelJob(job) }
    }

    private func startPolling(_ jobId: String) {
        pollTask?.cancel()
        activeJobId = jobId
        isWorking = true
        pollTask = Task { [weak self] in
            var since = 0
            var failures = 0
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    let job = try await self.api.job(jobId, wait: 25, since: since)
                    failures = 0
                    since = job.progressCount
                    self.progress = job.progress
                    if job.isFinished {
                        self.finish(job)
                        return
                    }
                } catch is CancellationError {
                    return
                } catch {
                    failures += 1
                    if failures >= 4 {
                        self.errorText = "\(error.localizedDescription). Ответ сохранится на сервере — открой диалог позже."
                        self.isWorking = false
                        self.activeJobId = nil
                        self.pollTask = nil
                        return
                    }
                    try? await Task.sleep(nanoseconds: UInt64(failures) * 2_000_000_000)
                }
            }
        }
    }

    private func finish(_ job: Job) {
        isWorking = false
        activeJobId = nil
        pollTask = nil
        if job.status == "done", let reply = job.reply {
            messages.append(ChatMessage(role: "assistant", text: reply, at: nil, jobId: job.id, source: nil))
            if settings.speakReplies { speech?.speak(reply) }
        } else {
            let text = job.error ?? "Неизвестная ошибка"
            messages.append(ChatMessage(role: "error", text: text, at: nil, jobId: job.id, source: nil))
        }
    }
}
