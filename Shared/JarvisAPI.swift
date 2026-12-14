import Foundation

enum JarvisAPIError: LocalizedError {
    case notConfigured
    case badURL
    case server(Int, String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Сервер не настроен: укажи адрес и токен в настройках на iPhone"
        case .badURL: return "Некорректный адрес сервера"
        case .server(let code, let message): return code == 401 ? "Неверный токен" : message
        case .transport(let message): return "Нет связи с сервером: \(message)"
        }
    }
}

/// HTTP-клиент Jarvis server. Работает и на iPhone, и на часах (URLSession).
struct JarvisAPI {
    let baseURL: String
    let token: String

    init(settings: JarvisSettings) {
        baseURL = settings.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        token = settings.token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 75
        config.timeoutIntervalForResource = 120
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    // MARK: - Endpoints

    func status() async throws -> ServerStatus {
        try await request("GET", "/api/status")
    }

    func conversations() async throws -> [ConversationSummary] {
        let list: ConversationList = try await request("GET", "/api/conversations")
        return list.conversations
    }

    func conversation(_ id: String) async throws -> Conversation {
        try await request("GET", "/api/conversations/\(id)")
    }

    func deleteConversation(_ id: String) async throws {
        let _: [String: Bool] = try await request("DELETE", "/api/conversations/\(id)")
    }

    func send(_ body: SendRequest) async throws -> SendResponse {
        try await request("POST", "/api/send", body: body)
    }

    /// Long-poll: сервер держит запрос до `wait` секунд или до нового прогресса/завершения.
    func job(_ id: String, wait: Int = 25, since: Int = 0) async throws -> Job {
        try await request("GET", "/api/jobs/\(id)?wait=\(wait)&since=\(since)")
    }

    func cancelJob(_ id: String) async throws -> Job {
        try await request("POST", "/api/jobs/\(id)/cancel")
    }

    func projects() async throws -> [Project] {
        let list: ProjectList = try await request("GET", "/api/projects")
        return list.projects
    }

    func createProject(name: String, git: String?) async throws {
        let _: [String: String] = try await request("POST", "/api/projects", body: CreateProjectRequest(name: name, git: git))
    }

    func diff(project: String) async throws -> ProjectDiff {
        try await request("GET", "/api/projects/\(escape(project))/diff")
    }

    func git(project: String, action: String) async throws -> GitActionResult {
        try await request("POST", "/api/projects/\(escape(project))/\(action)")
    }

    // MARK: - Transport

    private func escape(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? s
    }

    private func request<T: Decodable>(_ method: String, _ path: String) async throws -> T {
        try await request(method, path, bodyData: nil)
    }

    private func request<T: Decodable, B: Encodable>(_ method: String, _ path: String, body: B) async throws -> T {
        try await request(method, path, bodyData: try Self.encoder.encode(body))
    }

    private func request<T: Decodable>(_ method: String, _ path: String, bodyData: Data?) async throws -> T {
        guard !baseURL.isEmpty, !token.isEmpty else { throw JarvisAPIError.notConfigured }
        let trimmed = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: trimmed + path) else { throw JarvisAPIError.badURL }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bodyData {
            req.httpBody = bodyData
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: req)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw JarvisAPIError.transport(error.localizedDescription)
        }

        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let message = (try? Self.decoder.decode(APIErrorBody.self, from: data))?.error
                ?? String(data: data, encoding: .utf8)?.prefix(300).description
                ?? "HTTP \(code)"
            throw JarvisAPIError.server(code, message)
        }
        do {
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            AppLog.error(error, context: "Разбор ответа \(path)")
            throw JarvisAPIError.server(code, "Непонятный ответ сервера")
        }
    }
}
