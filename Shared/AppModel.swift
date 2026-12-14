import Foundation
import Combine

/// Списки диалогов и проектов с сервера (общие для iPhone и часов).
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var conversations: [ConversationSummary] = []
    @Published private(set) var projects: [Project] = []
    @Published private(set) var status: ServerStatus?
    @Published private(set) var isLoading = false
    @Published var errorText: String?

    let settings: JarvisSettings
    let speech = SpeechOutput()

    init(settings: JarvisSettings) {
        self.settings = settings
    }

    var api: JarvisAPI { JarvisAPI(settings: settings) }

    func refresh() async {
        guard settings.isConfigured else {
            errorText = JarvisAPIError.notConfigured.localizedDescription
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            async let c = api.conversations()
            async let p = api.projects()
            (conversations, projects) = try await (c, p)
            errorText = nil
        } catch is CancellationError {
        } catch {
            errorText = error.localizedDescription
        }
    }

    func refreshStatus() async {
        do {
            status = try await api.status()
            errorText = nil
        } catch {
            status = nil
            errorText = error.localizedDescription
        }
    }

    func delete(_ conversation: ConversationSummary) async {
        do {
            try await api.deleteConversation(conversation.id)
            conversations.removeAll { $0.id == conversation.id }
        } catch {
            errorText = error.localizedDescription
        }
    }

    func createProject(name: String, git: String?) async -> Bool {
        do {
            try await api.createProject(name: name, git: git)
            projects = try await api.projects()
            return true
        } catch {
            errorText = error.localizedDescription
            return false
        }
    }

    func session(mode: JarvisMode, project: String?) -> ChatSession {
        ChatSession(settings: settings, speech: speech, mode: mode, project: project)
    }

    func session(for summary: ConversationSummary) -> ChatSession {
        ChatSession(settings: settings, speech: speech, mode: summary.jarvisMode, project: summary.project, conversationId: summary.id)
    }
}
