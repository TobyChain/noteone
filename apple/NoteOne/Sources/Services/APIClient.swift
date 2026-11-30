import Foundation

extension Notification.Name {
    static let unauthorized = Notification.Name("unauthorized")
}

extension JSONDecoder.DateDecodingStrategy {
    /// Parses server ISO8601 timestamps that may or may not carry fractional seconds
    /// (e.g. "2026-06-12T03:14:00.000Z" or "2026-06-12T03:14:00Z"). The built-in
    /// `.iso8601` strategy rejects fractional seconds, so we try both formatters.
    static let iso8601WithOptionalFractional: JSONDecoder.DateDecodingStrategy = .custom { decoder in
        let raw = try decoder.singleValueContainer().decode(String.self)
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = withFraction.date(from: raw) ?? plain.date(from: raw) {
            return date
        }
        throw DecodingError.dataCorrupted(.init(
            codingPath: decoder.codingPath,
            debugDescription: "Unrecognized ISO8601 date: \(raw)"
        ))
    }
}

enum APIError: Error, LocalizedError {
    case invalidURL
    case unauthorized
    case notFound
    case serverError(Int)
    case serverMessage(statusCode: Int, message: String)
    case decodingError(Error)
    case networkError(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid URL"
        case .unauthorized: return L("云账号登录已失效，请重新登录", "Your cloud session expired. Sign in again.")
        case .notFound: return L("未找到资源", "Not found")
        case .serverError(let code):
            if code >= 500 {
                return L("服务器错误，请稍后重试", "Server error, please try again later")
            }
            return L("请求失败 (\(code))", "Request failed (\(code))")
        case .serverMessage(let code, let message):
            if code >= 500 {
                return L("服务器错误，请稍后重试", "Server error, please try again later") + ": \(message)"
            }
            return message
        case .decodingError(let err): return "Decoding error: \(err.localizedDescription)"
        case .networkError(let err): return L("网络错误: ", "Network error: ") + err.localizedDescription
        }
    }
}

/// Used to parse error messages from server JSON error responses.
private struct ServerErrorResponse: Decodable {
    let error: String?
    let message: String?
    let detail: String?
}

/// Events streamed from POST /api/chat-sessions/:id/messages (SSE).
enum ChatStreamEvent {
    case toolStart(callId: String, name: String, argsSummary: String?)
    case toolEnd(callId: String, name: String, durationMs: Int, preview: String, isError: Bool)
    /// Mid-reply assistant text emitted between tool rounds ("我先看看页面源码…").
    case intermediate(content: String)
    case message(ChatResponseMessage)
    case failure(String)
}

actor APIClient {
    static let shared = APIClient()

    private var baseURL = "https://benyg7877.cc"
    private var userId: String?
    private var authorizationGeneration = UUID()
    private var token: String?
    private var refreshToken: String?
    private var refreshTask: Task<CloudAuthResponse, Error>?
    private var refreshTaskId: UUID?
    private var lastRefreshFromGeneration: UUID?
    private var lastRefreshToGeneration: UUID?
    private var lastRefreshId: UUID?
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        // Offline edits return from the repository immediately; network refreshes use a bounded timeout.
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 1200
        self.session = URLSession(configuration: config)
    }

    func setToken(_ token: String?) {
        self.token = token
        if token == nil { refreshToken = nil }
        authorizationGeneration = UUID()
    }

    /// Only HTTPS services and explicit loopback development services are accepted.
    func configure(baseURL: String, token: String?, userId: String? = nil, refreshToken: String? = nil) throws {
        let value = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: value), let host = url.host,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host)),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { throw APIError.invalidURL }
        self.baseURL = value
        self.token = token
        self.userId = userId
        self.refreshToken = refreshToken
        refreshTask?.cancel(); refreshTask = nil; refreshTaskId = nil
        lastRefreshFromGeneration = nil; lastRefreshToGeneration = nil; lastRefreshId = nil
        authorizationGeneration = UUID()
    }

    func activeContext() -> (server: String, userId: String?) { (baseURL, userId) }

    func login(username: String, password: String) async throws -> CloudAuthResponse {
        struct Body: Encodable { let username: String; let password: String; let deviceId: String; let deviceName: String }
        return try await post("/auth/login", body: Body(username: username, password: password, deviceId: deviceId(), deviceName: String(ProcessInfo.processInfo.hostName.prefix(120))))
    }

    func register(username: String, password: String) async throws -> CloudAuthResponse {
        struct Body: Encodable { let username: String; let password: String; let deviceId: String; let deviceName: String }
        return try await post("/auth/register", body: Body(username: username, password: password, deviceId: deviceId(), deviceName: String(ProcessInfo.processInfo.hostName.prefix(120))))
    }

    private func deviceId() -> String {
        if let saved = UserDefaults.standard.string(forKey: "cloudDeviceId") { return saved }
        let value = UUID().uuidString.lowercased()
        UserDefaults.standard.set(value, forKey: "cloudDeviceId")
        return value
    }

    /// Every request for an expired account shares one refresh network operation.
    private func renewSession(server: String, userId: String?, requestGeneration: UUID) async throws {
        try checkContext(server: server, userId: userId)
        if authorizationGeneration != requestGeneration {
            guard lastRefreshFromGeneration == requestGeneration, lastRefreshToGeneration == authorizationGeneration else { throw CloudStoreError.accountChanged }
            return
        }
        guard let userId, let refreshToken, !refreshToken.isEmpty else { throw APIError.unauthorized }
        let task: Task<CloudAuthResponse, Error>
        let taskId: UUID
        if let existing = refreshTask, let existingId = refreshTaskId {
            task = existing; taskId = existingId
        } else {
            guard let url = URL(string: server + "/auth/refresh") else { throw APIError.invalidURL }
            var request = URLRequest(url: url); request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["refreshToken": refreshToken])
            let session = self.session
            task = Task {
                let data: Data
                let response: URLResponse
                do { (data, response) = try await session.data(for: request) }
                catch { throw APIError.networkError(error) }
                guard let http = response as? HTTPURLResponse else { throw APIError.networkError(URLError(.badServerResponse)) }
                if http.statusCode == 401 || http.statusCode == 403 { throw APIError.unauthorized }
                guard (200...299).contains(http.statusCode) else { throw APIError.serverError(http.statusCode) }
                let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
                return try decoder.decode(CloudAuthResponse.self, from: data)
            }
            taskId = UUID(); refreshTask = task; refreshTaskId = taskId
        }
        do {
            let response = try await task.value
            try checkContext(server: server, userId: userId)
            guard authorizationGeneration == requestGeneration || lastRefreshId == taskId else { throw CloudStoreError.accountChanged }
            if authorizationGeneration == requestGeneration {
                guard response.user.id == userId, !response.token.isEmpty, let nextRefresh = response.refreshToken, !nextRefresh.isEmpty else { throw CloudStoreError.invalidResponse }
                try CloudTokenKeychain.save(response.token, server: server, userId: userId)
                try CloudTokenKeychain.saveRefreshToken(nextRefresh, server: server, userId: userId)
                self.token = response.token; self.refreshToken = nextRefresh
                lastRefreshFromGeneration = requestGeneration
                authorizationGeneration = UUID(); lastRefreshToGeneration = authorizationGeneration; lastRefreshId = taskId
                Task { @MainActor in NotificationCenter.default.post(name: .cloudDataChanged, object: nil, userInfo: ["sessionRefreshed": true]) }
            }
            if refreshTaskId == taskId { refreshTask = nil; refreshTaskId = nil }
        } catch {
            if refreshTaskId == taskId { refreshTask = nil; refreshTaskId = nil }
            if case APIError.unauthorized = error, baseURL == server, self.userId == userId, authorizationGeneration == requestGeneration {
                reportUnauthorized(server: server, userId: userId, requestGeneration: requestGeneration)
            }
            throw error
        }
    }

    private func checkRequestGeneration(_ expected: UUID) throws {
        guard authorizationGeneration == expected || (lastRefreshFromGeneration == expected && lastRefreshToGeneration == authorizationGeneration) else { throw CloudStoreError.accountChanged }
    }

    func refreshSession(refreshToken: String, expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> CloudAuthResponse {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        struct Body: Encodable { let refreshToken: String }
        return try await post("/auth/refresh", body: Body(refreshToken: refreshToken))
    }

    /// Freezes and sends revocation independently of local credential cleanup.
    func beginLogoutSession(expectedServer: String, expectedUserId: String) throws {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        guard let url = URL(string: baseURL + "/auth/logout"), let token else { return }
        var request = URLRequest(url: url); request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let session = self.session
        Task { _ = try? await session.data(for: request) }
    }

    func syncBootstrap(pageToken: String? = nil, expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> SyncBootstrap {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        var query = [URLQueryItem(name: "limit", value: "200")]
        if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        return try await get(queryPath("/api/sync/bootstrap", items: query))
    }

    func syncChanges(cursor: String, expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> SyncChanges {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        return try await get(queryPath("/api/sync/changes", items: [URLQueryItem(name: "cursor", value: cursor), URLQueryItem(name: "limit", value: "200")]))
    }

    func syncMutations(_ mutations: [SyncMutation], expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> SyncMutationResponse {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        struct Body: Encodable { let mutations: [SyncMutation] }
        return try await post("/api/sync/mutations", body: Body(mutations: mutations))
    }

    private func queryPath(_ path: String, items: [URLQueryItem]) -> String {
        var c = URLComponents(); c.path = path; c.queryItems = items
        return c.string ?? path
    }

    private func checkContext(server: String, userId: String?) throws {
        guard baseURL == server, self.userId == userId else { throw CloudStoreError.accountChanged }
    }

    /// Authorization errors remain tied to the account and credential that produced them.
    private func reportUnauthorized(server: String, userId: String?, requestGeneration: UUID) {
        guard baseURL == server, self.userId == userId,
              (try? checkRequestGeneration(requestGeneration)) != nil else { return }
        var info = ["server": server, "generation": authorizationGeneration.uuidString]
        if let userId { info["userId"] = userId }
        NotificationCenter.default.post(name: .unauthorized, object: nil, userInfo: info)
    }

    func matchesAuthorization(server: String, userId: String, generation: String) -> Bool {
        baseURL == server && self.userId == userId && authorizationGeneration.uuidString == generation
    }

    private func checkExpected(server: String?, userId: String?) throws {
        if let server, server != baseURL { throw CloudStoreError.accountChanged }
        if let userId, userId != self.userId { throw CloudStoreError.accountChanged }
    }

    // MARK: - Local Session

    func openLocalSession() async throws -> LocalSessionResponse {
        return try await post("/auth/local", body: EmptyBody())
    }

    // MARK: - Notes

    /// The durable repository accepts edits before any network request is attempted.
    func createNote(_ request: CreateNoteRequest, expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> Note {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext()
        let note = try await CloudRepository.shared.createNote(request, expectedServer: context.server, expectedUserId: context.userId)
        Task { await CloudRepository.shared.synchronize() }
        return note
    }

    func listNotes(limit: Int = 50, offset: Int = 0) async throws -> [Note] {
        let context = activeContext()
        let bootstrapped = await CloudRepository.shared.hasBootstrap()
        try checkContext(server: context.server, userId: context.userId)
        if !bootstrapped {
            do {
                let response: NotesWrapper = try await get("/api/notes?limit=\(limit)&offset=\(offset)")
                try await CloudRepository.shared.cacheNotes(response.notes, expectedServer: context.server, expectedUserId: context.userId)
            } catch {
                try checkContext(server: context.server, userId: context.userId)
                guard await CloudRepository.shared.hasCachedNotes() else { throw error }
            }
        }
        return Array(try await CloudRepository.shared.listNotes(expectedServer: context.server, expectedUserId: context.userId).dropFirst(offset).prefix(limit))
    }

    func listNotesPage(limit: Int = 50, cursor: String? = nil) async throws -> NotesPage {
        let context = activeContext()
        let offset = cursor.flatMap { $0.hasPrefix("local:") ? Int($0.dropFirst(6)) : nil } ?? 0
        let bootstrapped = await CloudRepository.shared.hasBootstrap()
        try checkContext(server: context.server, userId: context.userId)
        if !bootstrapped, cursor?.hasPrefix("local:") != true {
            do {
                var items = [URLQueryItem(name: "limit", value: String(limit))]
                if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
                let page: NotesPage = try await get(queryPath("/api/notes", items: items))
                try await CloudRepository.shared.cacheNotes(page.notes, expectedServer: context.server, expectedUserId: context.userId)
                return NotesPage(notes: try await CloudRepository.shared.overlayNotes(page.notes, includeNew: cursor == nil, expectedServer: context.server, expectedUserId: context.userId), nextCursor: page.nextCursor)
            } catch {
                try checkContext(server: context.server, userId: context.userId)
                guard await CloudRepository.shared.hasCachedNotes() else { throw error }
            }
        }
        let notes = try await CloudRepository.shared.listNotes(expectedServer: context.server, expectedUserId: context.userId)
        let page = Array(notes.dropFirst(offset).prefix(limit))
        return NotesPage(notes: page, nextCursor: offset + limit < notes.count ? "local:\(offset + limit)" : nil)
    }

    func getNoteStatuses(ids: [String]) async throws -> [Note] {
        let context = activeContext()
        await CloudRepository.shared.synchronize()
        try checkContext(server: context.server, userId: context.userId)
        var result: [Note] = []
        for id in ids {
            do { result.append(try await CloudRepository.shared.getNote(id: id, expectedServer: context.server, expectedUserId: context.userId)) }
            catch APIError.notFound { continue }
        }
        try checkContext(server: context.server, userId: context.userId)
        return result
    }

    func getNote(id: String, expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> Note {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext()
        do {
            let local = try await CloudRepository.shared.getNote(id: id, expectedServer: context.server, expectedUserId: context.userId)
            try checkContext(server: context.server, userId: context.userId)
            return local
        } catch APIError.notFound {}
        try checkContext(server: context.server, userId: context.userId)
        let response: NoteWrapper = try await get("/api/notes/\(id)")
        try await CloudRepository.shared.cacheNotes([response.note], expectedServer: context.server, expectedUserId: context.userId)
        return try await CloudRepository.shared.getNote(id: id, expectedServer: context.server, expectedUserId: context.userId)
    }

    func updateNote(id: String, title: String? = nil, content: String? = nil, expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> Note {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext()
        let note = try await CloudRepository.shared.updateNote(id: id, title: title, content: content, expectedServer: context.server, expectedUserId: context.userId)
        Task { await CloudRepository.shared.synchronize() }
        return note
    }

    func deleteNote(id: String, expectedServer: String? = nil, expectedUserId: String? = nil) async throws {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext()
        try await CloudRepository.shared.trashNote(id: id, expectedServer: context.server, expectedUserId: context.userId)
        Task { await CloudRepository.shared.synchronize() }
    }

    func restoreNote(id: String, expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> Note {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext()
        let note = try await CloudRepository.shared.restoreNote(id: id, expectedServer: context.server, expectedUserId: context.userId)
        Task { await CloudRepository.shared.synchronize() }
        return note
    }

    func retryNote(id: String, expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> Note {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let response: NoteWrapper = try await post("/api/notes/\(id)/retry", body: EmptyBody())
        return response.note
    }

    func listTrash(expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> [Note] {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext()
        let bootstrapped = await CloudRepository.shared.hasBootstrap()
        try checkContext(server: context.server, userId: context.userId)
        if !bootstrapped {
            do {
                let response: NotesWrapper = try await get("/api/notes/trash")
                try await CloudRepository.shared.cacheNotes(response.notes, expectedServer: context.server, expectedUserId: context.userId)
            } catch {
                try checkContext(server: context.server, userId: context.userId)
                if !(await CloudRepository.shared.hasCachedNotes()) { throw error }
            }
        }
        return try await CloudRepository.shared.listNotes(includeTrash: true, expectedServer: context.server, expectedUserId: context.userId)
    }

    func permanentDeleteNote(id: String, expectedServer: String? = nil, expectedUserId: String? = nil) async throws {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext()
        try await CloudRepository.shared.permanentDeleteNote(id: id, expectedServer: context.server, expectedUserId: context.userId)
        Task { await CloudRepository.shared.synchronize() }
    }

    func emptyTrash(expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> Int {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext()
        let notes = try await listTrash()
        try checkContext(server: context.server, userId: context.userId)
        for note in notes { try await CloudRepository.shared.permanentDeleteNote(id: note.id, expectedServer: context.server, expectedUserId: context.userId) }
        Task { await CloudRepository.shared.synchronize() }
        return notes.count
    }

    // MARK: - Uploads

    /// Uploads image data as multipart/form-data and returns an absolute URL to the stored image.
    func uploadImage(data: Data, mimeType: String = "image/png", fileName: String = "image.png", expectedServer: String? = nil, expectedUserId: String? = nil, allowRefresh: Bool = true) async throws -> String {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext()
        let requestGeneration = authorizationGeneration
        guard let url = URL(string: "\(baseURL)/api/uploads/image") else {
            throw APIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        if let token = token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let boundary = "Boundary-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        let (respData, response) = try await session.data(for: req)
        try checkContext(server: context.server, userId: context.userId)
        try checkRequestGeneration(requestGeneration)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError(URLError(.badServerResponse))
        }
        switch http.statusCode {
        case 200...299:
            struct UploadResponse: Decodable { let url: String }
            let decoded = try JSONDecoder().decode(UploadResponse.self, from: respData)
            return decoded.url.hasPrefix("http") ? decoded.url : "\(baseURL)\(decoded.url)"
        case 401:
            if allowRefresh, refreshToken != nil {
                try await renewSession(server: context.server, userId: context.userId, requestGeneration: requestGeneration)
                return try await uploadImage(data: data, mimeType: mimeType, fileName: fileName, expectedServer: context.server, expectedUserId: context.userId, allowRefresh: false)
            }
            reportUnauthorized(server: context.server, userId: context.userId, requestGeneration: requestGeneration)
            throw APIError.unauthorized
        default:
            if let msg = parseErrorMessage(from: respData) {
                throw APIError.serverMessage(statusCode: http.statusCode, message: msg)
            }
            throw APIError.serverError(http.statusCode)
        }
    }

    // MARK: - Search

    func searchNotes(query: String, contentType: String? = nil, limit: Int = 20) async throws -> [SearchResult] {
        struct Body: Encodable {
            let query: String
            let contentType: String?
            let limit: Int
        }
        let context = activeContext()
        do {
            let response: SearchWrapper = try await post("/api/search", body: Body(query: query, contentType: contentType, limit: limit))
            return response.results
        } catch {
            try checkContext(server: context.server, userId: context.userId)
            switch error {
            case APIError.networkError, APIError.serverError(500...599), APIError.serverMessage(500...599, _): break
            default: throw error
            }
            let local = try await CloudRepository.shared.listNotes(expectedServer: context.server, expectedUserId: context.userId)
            let matches = local.filter { note in
                (contentType == nil || note.contentType.rawValue == contentType)
                && [note.title ?? "", note.content, note.aiSummary ?? "", (note.tags ?? []).map(\.name).joined(separator: " ")].joined(separator: " ").localizedCaseInsensitiveContains(query)
            }
            return matches.prefix(limit).map { note in
                SearchResult(id: note.id, title: note.title, content: note.content, contentType: note.contentType.rawValue,
                             sourceUrl: note.sourceUrl, sourceApp: note.sourceApp, author: note.author, authorOrg: note.authorOrg,
                             aiSummary: note.aiSummary, similarity: nil, createdAt: note.createdAt, updatedAt: note.updatedAt)
            }
        }
    }

    // MARK: - Tags

    func listTags(dimension: String? = nil) async throws -> [Tag] {
        let context = activeContext()
        let query = dimension.map { "?dimension=\($0)" } ?? ""
        if await CloudRepository.shared.hasBootstrap() {
            let tags = try await CloudRepository.shared.decodedEntities(Tag.self, kind: "tag", expectedServer: context.server, expectedUserId: context.userId)
            return dimension.map { value in tags.filter { $0.dimension.rawValue == value } } ?? tags
        }
        let response: TagsWrapper = try await get("/api/tags\(query)")
        return response.tags
    }

    // MARK: - Stats

    func getStats() async throws -> StatsResponse {
        let context = activeContext()
        if await CloudRepository.shared.hasBootstrap() {
            let notes = try await CloudRepository.shared.listNotes(expectedServer: context.server, expectedUserId: context.userId)
            let types = Dictionary(grouping: notes, by: { $0.contentType.rawValue }).map { ContentTypeCount(contentType: $0.key, count: $0.value.count) }.sorted { $0.count > $1.count }
            let tags = Dictionary(grouping: notes.flatMap { $0.tags ?? [] }, by: { "\($0.dimension)|\($0.name)" }).values.compactMap { group -> TagCount? in
                guard let first = group.first else { return nil }; return TagCount(name: first.name, dimension: first.dimension, count: group.count)
            }.sorted { $0.count > $1.count }
            return StatsResponse(totalNotes: notes.count, byContentType: types, topTags: tags)
        }
        return try await get("/api/stats")
    }

    // MARK: - Settings

    func getSettings() async throws -> SettingsResponse {
        let context = activeContext()
        if await CloudRepository.shared.hasBootstrap(), let settings = try await CloudRepository.shared.decodedEntities(SettingsResponse.self, kind: "settings", expectedServer: context.server, expectedUserId: context.userId).first { return settings }
        return try await get("/api/settings")
    }

    func updatePreferences(language: String? = nil, theme: String? = nil, expectedServer: String? = nil, expectedUserId: String? = nil) async throws {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext()
        try await CloudRepository.shared.updatePreferences(language: language, theme: theme, expectedServer: context.server, expectedUserId: context.userId)
        Task { await CloudRepository.shared.synchronize() }
    }

    func updateLLMSettings(apiKey: String?, baseUrl: String?, model: String?, expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> SettingsResponse {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        struct LLMBody: Encodable {
            let apiKey: String?
            let baseUrl: String?
            let model: String?
        }
        struct Body: Encodable { let llm: LLMBody }
        return try await patch("/api/settings", body: Body(llm: LLMBody(apiKey: apiKey, baseUrl: baseUrl, model: model)))
    }

    struct LLMTestResult: Decodable, Sendable {
        let ok: Bool
        let response: String?
        let error: String?
    }

    func testLLM(apiKey: String?, baseUrl: String?, model: String?, expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> LLMTestResult {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        struct Body: Encodable {
            let apiKey: String?
            let baseUrl: String?
            let model: String?
        }
        return try await post("/api/settings/test-llm", body: Body(apiKey: apiKey, baseUrl: baseUrl, model: model))
    }

    // MARK: - Local Data

    /// Deletes the authenticated cloud account only from the dedicated confirmed UI action.
    func deleteCloudAccount() async throws {
        _ = try await responseData("/api/account", method: "DELETE")
    }

    /// Cache clearing affects only this account's local repository.
    func clearLocalData() async throws { try await CloudRepository.shared.clearCache() }

    /// Download the user's full data export as a zip into a temporary file. Caller can
    /// hand the resulting URL to a share sheet / file viewer. When `includeSecrets` is true,
    /// LLM apiKeys and pipeline tokens are
    /// bundled so the target device can use them directly.
    func exportData(includeSecrets: Bool = false, expectedServer: String? = nil, expectedUserId: String? = nil, allowRefresh: Bool = true) async throws -> URL {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext(); let requestGeneration = authorizationGeneration
        var path = "/api/export"
        if includeSecrets { path += "?secrets=1" }
        guard let url = URL(string: "\(baseURL)\(path)") else { throw APIError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        if let token = token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (tempUrl, response) = try await session.download(for: req)
        try checkContext(server: context.server, userId: context.userId)
        try checkRequestGeneration(requestGeneration)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError(URLError(.badServerResponse))
        }
        switch http.statusCode {
        case 200...299:
            // Move out of URLSession's auto-cleanup directory and into our own temp file
            // with a stable name, so the share sheet shows a friendly filename.
            let stamp = ISO8601DateFormatter().string(from: Date()).prefix(10).replacingOccurrences(of: "-", with: "")
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("noteone-export-\(stamp).zip")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tempUrl, to: dest)
            return dest
        case 401:
            if allowRefresh, refreshToken != nil {
                try await renewSession(server: context.server, userId: context.userId, requestGeneration: requestGeneration)
                return try await exportData(includeSecrets: includeSecrets, expectedServer: context.server, expectedUserId: context.userId, allowRefresh: false)
            }
            reportUnauthorized(server: context.server, userId: context.userId, requestGeneration: requestGeneration)
            throw APIError.unauthorized
        default:
            throw APIError.serverError(http.statusCode)
        }
    }

    func newloreConfigURL() -> URL? {
        guard let token else { return nil }
        var comps = URLComponents(string: "\(baseURL)/newlore/")
        comps?.queryItems = [URLQueryItem(name: "token", value: token)]
        return comps?.url
    }

    // MARK: - Chat Sessions

    func createChatSession(title: String? = nil) async throws -> ChatSession {
        struct Body: Encodable { let title: String? }
        return try await post("/api/chat-sessions", body: Body(title: title))
    }

    func listChatSessions() async throws -> [ChatSession] {
        let context = activeContext()
        if await CloudRepository.shared.hasBootstrap() { return try await CloudRepository.shared.decodedEntities(ChatSession.self, kind: "chatSession", expectedServer: context.server, expectedUserId: context.userId).sorted { $0.updatedAt > $1.updatedAt } }
        return try await get("/api/chat-sessions")
    }

    func getChatSession(id: String) async throws -> ChatSessionDetail {
        let context = activeContext()
        if await CloudRepository.shared.hasBootstrap() {
            guard let session = try await CloudRepository.shared.decodedEntities(ChatSession.self, kind: "chatSession", expectedServer: context.server, expectedUserId: context.userId).first(where: { $0.id == id }) else { throw APIError.notFound }
            let messages = try await CloudRepository.shared.decodedEntities(ServerChatMessage.self, kind: "chatMessage", expectedServer: context.server, expectedUserId: context.userId).filter { $0.sessionId == id }.sorted { $0.createdAt < $1.createdAt }
            return ChatSessionDetail(id: session.id, userId: session.userId, title: session.title, createdAt: session.createdAt, updatedAt: session.updatedAt, messages: messages)
        }
        return try await get("/api/chat-sessions/\(id)")
    }

    func deleteChatSession(id: String) async throws {
        let _: DeleteWrapper = try await delete("/api/chat-sessions/\(id)")
    }

    func sendSessionMessage(sessionId: String, message: String) async throws -> ChatResponseMessage {
        struct Body: Encodable { let message: String }
        struct Resp: Decodable { let message: ChatResponseMessage }
        let response: Resp = try await post("/api/chat-sessions/\(sessionId)/messages", body: Body(message: message))
        return response.message
    }

    /// Streams the reply via SSE, yielding tool_start/tool_end events as Notty works and
    /// finally the assistant message. Falls out of the stream on `error` events.
    func streamSessionMessage(sessionId: String, message: String) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let context = activeContext(); let requestGeneration = authorizationGeneration
                    guard let url = URL(string: "\(baseURL)/api/chat-sessions/\(sessionId)/messages") else {
                        throw APIError.invalidURL
                    }
                    var req = URLRequest(url: url)
                    req.httpMethod = "POST"
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    if let token {
                        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    }
                    struct Body: Encodable { let message: String }
                    req.httpBody = try JSONEncoder().encode(Body(message: message))

                    var (bytes, response) = try await session.bytes(for: req)
                    if (response as? HTTPURLResponse)?.statusCode == 401, refreshToken != nil {
                        try await renewSession(server: context.server, userId: context.userId, requestGeneration: requestGeneration)
                        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
                        (bytes, response) = try await session.bytes(for: req)
                    }
                    try checkContext(server: context.server, userId: context.userId)
                    try checkRequestGeneration(requestGeneration)
                    guard let http = response as? HTTPURLResponse else {
                        throw APIError.networkError(URLError(.badServerResponse))
                    }
                    guard (200...299).contains(http.statusCode) else {
                        var body = Data()
                        for try await byte in bytes { body.append(byte) }
                        try checkContext(server: context.server, userId: context.userId)
                        try checkRequestGeneration(requestGeneration)
                        if http.statusCode == 401 {
                            reportUnauthorized(server: context.server, userId: context.userId, requestGeneration: requestGeneration)
                            throw APIError.unauthorized
                        }
                        throw APIError.serverMessage(
                            statusCode: http.statusCode,
                            message: parseErrorMessage(from: body) ?? L("请求失败", "Request failed")
                        )
                    }

                    var eventName = ""
                    for try await line in bytes.lines {
                        try checkContext(server: context.server, userId: context.userId)
                        try checkRequestGeneration(requestGeneration)
                        if line.hasPrefix("event:") {
                            eventName = line.dropFirst("event:".count).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:"), let data = String(line.dropFirst("data:".count))
                            .trimmingCharacters(in: .whitespaces).data(using: .utf8),
                            let event = Self.parseStreamEvent(eventName, data: data) {
                            if case .failure(let message) = event {
                                throw APIError.serverMessage(statusCode: 500, message: message)
                            }
                            continuation.yield(event)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func parseStreamEvent(_ name: String, data: Data) -> ChatStreamEvent? {
        struct ToolStart: Decodable { let callId: String; let name: String; let argsSummary: String? }
        struct ToolEnd: Decodable { let callId: String; let name: String; let durationMs: Int?; let preview: String?; let isError: Bool? }
        struct ErrorPayload: Decodable { let error: String }
        struct IntermediatePayload: Decodable { let content: String }
        switch name {
        case "tool_start":
            guard let p = try? JSONDecoder().decode(ToolStart.self, from: data) else { return nil }
            return .toolStart(callId: p.callId, name: p.name, argsSummary: p.argsSummary)
        case "tool_end":
            guard let p = try? JSONDecoder().decode(ToolEnd.self, from: data) else { return nil }
            return .toolEnd(callId: p.callId, name: p.name, durationMs: p.durationMs ?? 0, preview: p.preview ?? "", isError: p.isError ?? false)
        case "intermediate":
            guard let p = try? JSONDecoder().decode(IntermediatePayload.self, from: data),
                  !p.content.isEmpty else { return nil }
            return .intermediate(content: p.content)
        case "message":
            guard let m = try? JSONDecoder().decode(ChatResponseMessage.self, from: data) else { return nil }
            return .message(m)
        case "error":
            let p = try? JSONDecoder().decode(ErrorPayload.self, from: data)
            return .failure(p?.error ?? "Unknown error")
        default:
            return nil
        }
    }

    /// Uploads a previously-exported zip to restore notes/tags/chat into this account.
    struct ImportResult: Decodable {
        let ok: Bool
        let imported: ImportCounts?
        let configRestored: Bool?
        let settingsRestored: Bool?
        let error: String?
    }
    struct ImportCounts: Decodable {
        let notes: Int
        let tags: Int
        let noteTags: Int
        let chatSessions: Int
        let chatMessages: Int
        let images: Int
        let dailyReports: Int?
        let scheduledTasks: Int?
    }

    func importData(fileURL: URL, expectedServer: String? = nil, expectedUserId: String? = nil, allowRefresh: Bool = true) async throws -> ImportResult {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext(); let requestGeneration = authorizationGeneration
        guard let url = URL(string: "\(baseURL)/api/import") else { throw APIError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/zip", forHTTPHeaderField: "Content-Type")
        if let token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        // Upload the raw zip bytes; the server reads the body directly (no multipart).
        let (data, response) = try await session.upload(for: req, fromFile: fileURL)
        try checkContext(server: context.server, userId: context.userId)
        try checkRequestGeneration(requestGeneration)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError(URLError(.badServerResponse))
        }
        switch http.statusCode {
        case 200...299:
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            return try decoder.decode(ImportResult.self, from: data)
        case 401:
            if allowRefresh, refreshToken != nil {
                try await renewSession(server: context.server, userId: context.userId, requestGeneration: requestGeneration)
                return try await importData(fileURL: fileURL, expectedServer: context.server, expectedUserId: context.userId, allowRefresh: false)
            }
            reportUnauthorized(server: context.server, userId: context.userId, requestGeneration: requestGeneration)
            throw APIError.unauthorized
        default:
            if let msg = parseErrorMessage(from: data) {
                throw APIError.serverMessage(statusCode: http.statusCode, message: msg)
            }
            throw APIError.serverError(http.statusCode)
        }
    }

    // MARK: - Reports

    /// Generate a daily report for the specified date (idempotent: returns existing if completed).
    func generateDailyReport(date: String? = nil, style: ReportStyle = .minimal, depth: ReportDepth = .brief) async throws -> DailyReport {
        struct Body: Encodable {
            let date: String?
            let style: String
            let depth: String
        }
        return try await post("/api/reports/daily", body: Body(date: date, style: style.rawValue, depth: depth.rawValue))
    }

    /// List all daily reports for the current user.
    func listReports() async throws -> [DailyReport] {
        let context = activeContext()
        if await CloudRepository.shared.hasBootstrap() { return try await CloudRepository.shared.decodedEntities(DailyReport.self, kind: "dailyReport", expectedServer: context.server, expectedUserId: context.userId).sorted { $0.date > $1.date } }
        struct Resp: Decodable { let reports: [DailyReport] }
        let response: Resp = try await get("/api/reports")
        return response.reports
    }

    /// Get a single daily report by ID.
    func getReport(id: String) async throws -> DailyReport {
        let context = activeContext()
        if await CloudRepository.shared.hasBootstrap() {
            guard let report = try await CloudRepository.shared.decodedEntities(DailyReport.self, kind: "dailyReport", expectedServer: context.server, expectedUserId: context.userId).first(where: { $0.id == id }) else { throw APIError.notFound }
            return report
        }
        return try await get("/api/reports/\(id)")
    }

    /// Delete a daily report.
    func deleteReport(id: String) async throws {
        let _: DeleteWrapper = try await delete("/api/reports/\(id)")
    }

    // MARK: - NewLore

    func listNewLoreReports() async throws -> [NewLoreReportMeta] {
        let context = activeContext()
        if await CloudRepository.shared.hasBootstrap() { return try await CloudRepository.shared.decodedEntities(NewLoreReportMeta.self, kind: "newloreReport", expectedServer: context.server, expectedUserId: context.userId).sorted { $0.date > $1.date } }
        let response: NewLoreReportsResponse = try await get("/api/newlore/reports")
        return response.reports
    }

    func getNewLoreReport(date: String) async throws -> NewLoreReportResponse {
        let resource = await CloudRepository.shared.entities("newloreReport").first { $0.payload["date"]?.stringValue == date || $0.entityId == date }
        let path = resource?.payload["resourcePath"]?.stringValue ?? "/api/newlore/reports/\(date)"
        let revision = resource?.payload["resourceRevision"]?.stringValue
        let requestPath = revision.map { queryPath(path, items: [URLQueryItem(name: "revision", value: $0)]) } ?? path
        return try await get(requestPath)
    }

    /// Restore the report's independent formatting marks.
    func getNewLoreHighlights(date: String) async throws -> NewLoreHighlightsResponse {
        try await get("/api/newlore/reports/\(date)/highlights")
    }

    /// Persist formatting without creating a note.
    func saveNewLoreHighlight(date: String, request: NewLoreHighlightRequest) async throws -> NewLoreHighlightsResponse {
        try await post("/api/newlore/reports/\(date)/highlights", body: request)
    }

    /// Remove formatting while preserving previously captured excerpts.
    func cancelNewLoreHighlight(date: String, id: String) async throws -> NewLoreHighlightsResponse {
        try await delete("/api/newlore/reports/\(date)/highlights/\(id)")
    }

    /// Append one persisted excerpt to this report's ordered note.
    func quickNoteNewLoreHighlight(date: String, id: String) async throws -> NewLoreHighlightsResponse {
        try await post("/api/newlore/reports/\(date)/highlights/\(id)/quick-note", body: EmptyBody())
    }

    struct NewLoreReportPath: Decodable { let date: String; let path: String }

    func getNewLoreReportPath(date: String) async throws -> String {
        let resp: NewLoreReportPath = try await get("/api/newlore/reports/\(date)/path")
        return resp.path
    }

    func getNewLoreConfig() async throws -> NewLoreConfig {
        return try await get("/api/newlore/config")
    }

    func updateNewLoreConfig(updates: [String: Any]) async throws -> NewLoreConfig {
        let bodyData = try JSONSerialization.data(withJSONObject: updates)
        return try await requestRaw("/api/newlore/config", method: "PATCH", bodyData: bodyData)
    }

    func triggerNewLore(date: String?) async throws -> NewLoreTriggerResponse {
        struct Body: Encodable { let date: String? }
        return try await post("/api/newlore/trigger", body: Body(date: date))
    }

    func getNewLoreStatus() async throws -> NewLoreRunStatus {
        return try await get("/api/newlore/status")
    }

    struct NewLoreAbortResponse: Decodable { let killed: Bool; let message: String }

    func abortNewLore() async throws -> NewLoreAbortResponse {
        return try await post("/api/newlore/abort", body: EmptyBody())
    }

    struct NewLoreDocsPath: Decodable { let path: String }

    func getNewLoreDocsPath() async throws -> String {
        let resp: NewLoreDocsPath = try await get("/api/newlore/docs-path")
        return resp.path
    }

    struct NewLoreSummarizeResponse: Decodable { let date: String; let summary: String }

    func summarizeNewLore(date: String) async throws -> NewLoreSummarizeResponse {
        struct Body: Encodable { let date: String }
        return try await post("/api/newlore/summarize", body: Body(date: date))
    }

    struct NewLoreDeleteResponse: Decodable { let deleted: Bool; let date: String }

    func deleteNewLoreReport(date: String) async throws -> NewLoreDeleteResponse {
        return try await delete("/api/newlore/reports/\(date)")
    }

    // MARK: - FarView

    func getFarViewOverview() async throws -> FarViewOverviewResponse {
        return try await get("/api/farview/overview")
    }

    /// Read one topic's evidence using a single encoded path component.
    func getFarViewTopic(id: String) async throws -> FarViewTopicResponse {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let encodedID = id.addingPercentEncoding(withAllowedCharacters: allowed) else {
            throw APIError.invalidURL
        }
        return try await get("/api/farview/topics/\(encodedID)")
    }

    func getFarViewStatus() async throws -> FarViewStatusResponse {
        return try await get("/api/farview/status")
    }

    func refreshFarView() async throws -> FarViewRefreshResponse {
        return try await post("/api/farview/refresh", body: EmptyBody())
    }

    private struct EmptyBody: Encodable {}

    /// Attempts to parse a human-readable error message from the server's JSON response body.
    private func parseErrorMessage(from data: Data) -> String? {
        guard let decoded = try? JSONDecoder().decode(ServerErrorResponse.self, from: data) else {
            return nil
        }
        return decoded.error ?? decoded.message ?? decoded.detail
    }

    // MARK: - HTTP Methods

    private func get<T: Decodable>(_ path: String) async throws -> T {
        return try await request(path, method: "GET")
    }

    private func post<B: Encodable, T: Decodable>(_ path: String, body: B) async throws -> T {
        return try await request(path, method: "POST", body: body)
    }

    private func patch<B: Encodable, T: Decodable>(_ path: String, body: B) async throws -> T {
        return try await request(path, method: "PATCH", body: body)
    }

    private func delete<T: Decodable>(_ path: String) async throws -> T {
        return try await request(path, method: "DELETE")
    }

    private func request<T: Decodable>(_ path: String, method: String, body: (any Encodable)? = nil) async throws -> T {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let data = try await responseData(path, method: method, bodyData: try body.map { try encoder.encode($0) })
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601WithOptionalFractional
        do { return try decoder.decode(T.self, from: data) }
        catch { throw APIError.decodingError(error) }
    }

    private func requestRaw<T: Decodable>(_ path: String, method: String, bodyData: Data? = nil) async throws -> T {
        let data = try await responseData(path, method: method, bodyData: bodyData)
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601WithOptionalFractional
        return try decoder.decode(T.self, from: data)
    }

    /// Freezes authorization for the request and rejects a response after an account switch.
    private func responseData(_ path: String, method: String, bodyData: Data? = nil, allowRefresh: Bool = true) async throws -> Data {
        let context = activeContext()
        let requestGeneration = authorizationGeneration
        guard let url = URL(string: "\(context.server)\(path)") else { throw APIError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        req.httpBody = bodyData
        let cacheable = method == "GET" && !path.hasPrefix("/api/sync/")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: req) }
        catch {
            try checkContext(server: context.server, userId: context.userId)
            try checkRequestGeneration(requestGeneration)
            if cacheable, let cached = try await CloudRepository.shared.cachedResponse(path, expectedServer: context.server, expectedUserId: context.userId) {
                try checkContext(server: context.server, userId: context.userId)
                try checkRequestGeneration(requestGeneration)
                return cached
            }
            throw APIError.networkError(error)
        }
        try checkContext(server: context.server, userId: context.userId)
        try checkRequestGeneration(requestGeneration)
        guard let http = response as? HTTPURLResponse else { throw APIError.networkError(URLError(.badServerResponse)) }
        switch http.statusCode {
        case 200...299:
            if cacheable { try await CloudRepository.shared.cacheResponse(path, data: data, expectedServer: context.server, expectedUserId: context.userId) }
            try checkContext(server: context.server, userId: context.userId)
            try checkRequestGeneration(requestGeneration)
            if method != "GET", !path.hasPrefix("/api/sync/"), !path.hasPrefix("/auth/") { Task { await CloudRepository.shared.synchronize() } }
            return data
        case 401:
            if allowRefresh, !path.hasPrefix("/auth/"), refreshToken != nil {
                try await renewSession(server: context.server, userId: context.userId, requestGeneration: requestGeneration)
                return try await responseData(path, method: method, bodyData: bodyData, allowRefresh: false)
            }
            reportUnauthorized(server: context.server, userId: context.userId, requestGeneration: requestGeneration)
            throw APIError.unauthorized
        default:
            if cacheable, http.statusCode >= 500, let cached = try await CloudRepository.shared.cachedResponse(path, expectedServer: context.server, expectedUserId: context.userId) {
                try checkContext(server: context.server, userId: context.userId)
                try checkRequestGeneration(requestGeneration)
                return cached
            }
            if let message = parseErrorMessage(from: data) { throw APIError.serverMessage(statusCode: http.statusCode, message: message) }
            if http.statusCode == 404 { throw APIError.notFound }
            throw APIError.serverError(http.statusCode)
        }
    }

    /// Origin comparison uses default HTTP ports when URLs omit an explicit port.
    private func isSameOrigin(_ resource: URL, _ service: URL) -> Bool {
        let resourceScheme = resource.scheme?.lowercased()
        let serviceScheme = service.scheme?.lowercased()
        let resourcePort = resource.port ?? (resourceScheme == "https" ? 443 : 80)
        let servicePort = service.port ?? (serviceScheme == "https" ? 443 : 80)
        return resourceScheme == serviceScheme && resource.host?.lowercased() == service.host?.lowercased() && resourcePort == servicePort
    }

    /// Same-service resources use the account token; external source images never receive it.
    func authenticatedImageData(url: URL, expectedServer: String? = nil, expectedUserId: String? = nil, allowRefresh: Bool = true) async throws -> Data {
        try checkExpected(server: expectedServer, userId: expectedUserId)
        let context = activeContext()
        let requestGeneration = authorizationGeneration
        guard let service = URL(string: context.server), let resolved = URL(string: url.absoluteString, relativeTo: service)?.absoluteURL,
              ["https", "http"].contains(resolved.scheme ?? "") else { throw APIError.invalidURL }
        var request = URLRequest(url: resolved)
        if isSameOrigin(resolved, service), let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        try checkContext(server: context.server, userId: context.userId)
        try checkRequestGeneration(requestGeneration)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            if (response as? HTTPURLResponse)?.statusCode == 401 {
                let challengedURL = response.url ?? resolved
                guard isSameOrigin(challengedURL, service) else { throw APIError.serverError(401) }
                if allowRefresh, refreshToken != nil {
                    try await renewSession(server: context.server, userId: context.userId, requestGeneration: requestGeneration)
                    return try await authenticatedImageData(url: challengedURL, expectedServer: context.server, expectedUserId: context.userId, allowRefresh: false)
                }
                reportUnauthorized(server: context.server, userId: context.userId, requestGeneration: requestGeneration)
                throw APIError.unauthorized
            }
            throw APIError.serverError((response as? HTTPURLResponse)?.statusCode ?? 500)
        }
        return data
    }

}

// MARK: - Response Wrappers

private struct NoteWrapper: Decodable { let note: Note }
private struct NotesWrapper: Decodable { let notes: [Note] }
private struct TagsWrapper: Decodable { let tags: [Tag] }
private struct DeleteWrapper: Decodable { let deleted: Bool }
private struct SearchWrapper: Decodable { let results: [SearchResult] }
