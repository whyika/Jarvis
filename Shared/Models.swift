import Foundation

/// Чем отвечает Джарвис.
enum Engine: String, Codable, CaseIterable, Identifiable {
    case codex
    case claude

    var id: String { rawValue }

    var title: String {
        switch self {
        case .codex: return "GPT"
        case .claude: return "Claude"
        }
    }
}

/// Разговор или вайбкодинг в проекте.
enum ChatMode: String, Codable, CaseIterable, Identifiable {
    case chat
    case code

    var id: String { rawValue }
}

/// Режим, который выбирает пользователь: пара (движок, режим).
enum JarvisMode: String, CaseIterable, Identifiable, Codable {
    case gptChat
    case claudeChat
    case codexCode
    case claudeCode

    var id: String { rawValue }

    var engine: Engine {
        switch self {
        case .gptChat, .codexCode: return .codex
        case .claudeChat, .claudeCode: return .claude
        }
    }

    var mode: ChatMode {
        switch self {
        case .gptChat, .claudeChat: return .chat
        case .codexCode, .claudeCode: return .code
        }
    }

    var title: String {
        switch self {
        case .gptChat: return "Чат GPT"
        case .claudeChat: return "Чат Claude"
        case .codexCode: return "Codex: код"
        case .claudeCode: return "Claude Code"
        }
    }

    var symbol: String {
        switch self {
        case .gptChat: return "bubble.left.and.bubble.right"
        case .claudeChat: return "sparkles"
        case .codexCode: return "chevron.left.forwardslash.chevron.right"
        case .claudeCode: return "hammer"
        }
    }

    init(engine: Engine, mode: ChatMode) {
        switch (engine, mode) {
        case (.codex, .chat): self = .gptChat
        case (.claude, .chat): self = .claudeChat
        case (.codex, .code): self = .codexCode
        case (.claude, .code): self = .claudeCode
        }
    }
}

struct ChatMessage: Codable, Identifiable, Equatable {
    var role: String          // user | assistant | error
    var text: String
    var at: String?
    var jobId: String?
    var source: String?

    var id: String { "\(role)|\(at ?? "")|\(jobId ?? "")|\(text.hashValue)" }
    var isUser: Bool { role == "user" }
    var isError: Bool { role == "error" }
}

struct ConversationSummary: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var engine: Engine
    var mode: ChatMode
    var project: String?
    var createdAt: String
    var updatedAt: String
    var busy: Bool
    var lastMessage: String

    var jarvisMode: JarvisMode { JarvisMode(engine: engine, mode: mode) }
}

struct Conversation: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var engine: Engine
    var mode: ChatMode
    var project: String?
    var createdAt: String
    var updatedAt: String
    var messages: [ChatMessage]
    var busy: Bool
    var activeJobId: String?
}

struct ConversationList: Codable {
    var conversations: [ConversationSummary]
}

struct SendRequest: Codable {
    var conversationId: String?
    var engine: Engine?
    var mode: ChatMode?
    var project: String?
    var text: String
    var brief: Bool
    var source: String
}

struct SendResponse: Codable {
    var conversationId: String
    var jobId: String
    var conversation: ConversationSummary
}

struct Job: Codable, Equatable {
    var id: String
    var conversationId: String
    var status: String        // queued | running | done | error
    var reply: String?
    var error: String?
    var progress: [String]
    var progressCount: Int

    var isFinished: Bool { status == "done" || status == "error" }
}

struct Project: Codable, Identifiable, Equatable, Hashable {
    var name: String
    var isGit: Bool
    var branch: String?
    var lastCommit: String?
    var dirty: Bool
    var remote: String?

    var id: String { name }
}

struct ProjectList: Codable {
    var projects: [Project]
}

struct CreateProjectRequest: Codable {
    var name: String
    var git: String?
}

struct ProjectDiff: Codable {
    var status: String
    var log: String
    var lastCommit: String
    var uncommitted: String
}

struct GitActionResult: Codable {
    var ok: Bool
    var output: String
}

struct ServerStatus: Codable {
    struct Codex: Codable { var version: String?; var login: String?; var ok: Bool }
    struct Claude: Codable { var version: String?; var tokenConfigured: Bool }
    var server: String
    var codex: Codex
    var claude: Claude
    var running: Int
    var queued: Int
}

struct APIErrorBody: Codable {
    var error: String
}
