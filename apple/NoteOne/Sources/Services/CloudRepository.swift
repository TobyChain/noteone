import Foundation
import CryptoKit

extension Notification.Name {
    static let cloudDataChanged = Notification.Name("cloudDataChanged")
}

enum CloudStoreError: LocalizedError {
    case signedOut, accountChanged, pendingEdits, unsupportedProtocol, invalidResponse
    var errorDescription: String? {
        switch self {
        case .signedOut: return L("请先登录云账号", "Sign in to your cloud account")
        case .accountChanged: return L("账号已切换，请重新打开此内容", "The account changed. Reopen this content.")
        case .pendingEdits: return L("请先同步编辑并处理草稿，再清除缓存", "Sync pending edits and resolve drafts before clearing the cache")
        case .unsupportedProtocol: return L("同步协议需要更新客户端", "Update the app to use this sync protocol")
        case .invalidResponse: return L("同步响应缺少确认数据，编辑已保留", "The sync response is incomplete. Your edits are preserved.")
        }
    }
}

private struct StoredMutation: Codable, Sendable {
    let mutationId: String
    let entity: String
    let entityId: String
    let operation: String
    var baseVersion: Int?
    let payload: [String: JSONValue]
    var sent: Bool = false
    var key: String { "\(entity):\(entityId)" }
}

private struct CloudSnapshot: Codable {
    var entities: [String: SyncEntity] = [:]
    var mutations: [StoredMutation] = []
    var drafts: [ConflictDraft] = []
    var cachedResponses: [String: Data] = [:]
    var bootstrapComplete = false
    var bootstrapPage: String?
    var cursor: String?
    var lastSyncedAt: Date?
}

/// One atomic account file stores canonical entities, the durable outbox and conflict drafts.
/// UI reads overlay pending edits; network retries reuse the already persisted wire operation.
actor CloudRepository {
    static let shared = CloudRepository()
    private var snapshot = CloudSnapshot()
    private var scope: String?
    private var server: String?
    private var userId: String?
    private var fileURL: URL?
    private var generation = UUID()
    private var synchronizing = false
    private var lastError: String?
    private let applicationSupportDirectory: URL

    /// Allows an independent repository directory while keeping account partitioning identical.
    init(applicationSupportDirectory: URL? = nil) {
        self.applicationSupportDirectory = applicationSupportDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// Restores only the named account and leaves every other account directory intact.
    func activate(server: String, userId: String) throws {
        let normalized = server.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let nextScope = "\(normalized)|\(userId)"
        guard scope != nextScope else { return }
        let directory = applicationSupportDirectory.appendingPathComponent("NoteOne/cloud/\(Self.partition(nextScope))", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let nextFile = directory.appendingPathComponent("repository.json")
        let nextSnapshot: CloudSnapshot
        if FileManager.default.fileExists(atPath: nextFile.path) {
            nextSnapshot = try Self.decoder().decode(CloudSnapshot.self, from: Data(contentsOf: nextFile))
        } else { nextSnapshot = CloudSnapshot() }
        generation = UUID()
        scope = nextScope
        self.server = normalized
        self.userId = userId
        fileURL = nextFile
        snapshot = nextSnapshot
        lastError = nil
        changed()
    }

    /// Detaches account memory without deleting its data or unsent edits.
    func deactivate() {
        generation = UUID()
        scope = nil; server = nil; userId = nil; fileURL = nil
        snapshot = CloudSnapshot()
        lastError = nil
        changed()
    }

    /// A cache reset is available only when all locally owned edits have been resolved.
    func clearCache(expectedServer: String? = nil, expectedUserId: String? = nil) throws {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        guard snapshot.mutations.isEmpty, snapshot.drafts.isEmpty else { throw CloudStoreError.pendingEdits }
        try commit(CloudSnapshot())
        generation = UUID()
        changed()
    }

    func status() -> SyncStatus {
        SyncStatus(pendingCount: snapshot.mutations.count, lastError: lastError, lastSyncedAt: snapshot.lastSyncedAt)
    }

    func hasBootstrap() -> Bool { snapshot.bootstrapComplete }
    func hasCachedNotes() -> Bool { snapshot.entities.values.contains { $0.entity == "note" } || snapshot.mutations.contains { $0.entity == "note" } }
    func activeUserId() -> String? { userId }

    /// This digest also names image/capture partitions without exposing a username on disk.
    static func partition(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Returns canonical entities with each queued edit applied in capture order.
    func entities(_ kind: String) -> [SyncEntity] {
        var merged = snapshot.entities.filter { $0.value.entity == kind }
        for edit in snapshot.mutations where edit.entity == kind {
            if edit.operation == "delete" {
                merged.removeValue(forKey: edit.key)
                continue
            }
            let old = merged[edit.key]
            let payload = (old?.payload ?? [:]).merging(edit.payload) { _, local in local }
            merged[edit.key] = SyncEntity(entity: kind, entityId: edit.entityId, version: old?.version ?? 0, deleted: false, payload: payload)
        }
        return merged.values.filter { !$0.deleted }
    }

    func decodedEntities<T: Decodable & Sendable>(_ type: T.Type, kind: String, expectedServer: String? = nil, expectedUserId: String? = nil) throws -> [T] {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        return try entities(kind).map { try decodePayload(type, entity: $0) }
    }

    func listNotes(includeTrash: Bool = false, expectedServer: String? = nil, expectedUserId: String? = nil) throws -> [Note] {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        return try entities("note").map { try decodePayload(Note.self, entity: $0) }
            .filter { includeTrash ? $0.status == .trashed : $0.status != .trashed }
            .sorted { $0.createdAt == $1.createdAt ? $0.id > $1.id : $0.createdAt > $1.createdAt }
    }

    func getNote(id: String, expectedServer: String? = nil, expectedUserId: String? = nil) throws -> Note {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        guard let entity = entities("note").first(where: { $0.entityId == id }) else { throw APIError.notFound }
        return try decodePayload(Note.self, entity: entity)
    }

    /// Uses a stable caller ID for captures so replay cannot duplicate a note.
    func createNote(_ request: CreateNoteRequest, id: String = UUID().uuidString.lowercased(), expectedServer: String? = nil, expectedUserId: String? = nil) throws -> Note {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        if let existing = entities("note").first(where: { $0.entityId == id }) { return try decodePayload(Note.self, entity: existing) }
        let now = Date()
        let note = Note(id: id, contentType: ContentType(rawValue: request.contentType) ?? .text,
                        title: request.title ?? String(request.content.prefix(40)), content: request.content,
                        sourceUrl: request.sourceUrl, sourceApp: request.sourceApp, author: request.author,
                        authorOrg: request.authorOrg, aiSummary: nil, status: .active, deletedAt: nil,
                        tags: [], createdAt: now, updatedAt: now)
        try enqueue(entity: "note", id: id, operation: "create", payload: Self.payload(note))
        return note
    }

    func updateNote(id: String, title: String?, content: String?, expectedServer: String? = nil, expectedUserId: String? = nil) throws -> Note {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        _ = try getNote(id: id)
        var patch: [String: JSONValue] = [:]
        if let title { patch["title"] = .string(title) }
        if let content { patch["content"] = .string(content) }
        patch["updatedAt"] = .string(Self.dateString(Date()))
        try enqueue(entity: "note", id: id, operation: "update", payload: patch)
        return try getNote(id: id)
    }

    func trashNote(id: String, expectedServer: String? = nil, expectedUserId: String? = nil) throws {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        _ = try getNote(id: id)
        try enqueue(entity: "note", id: id, operation: "update", payload: ["status": .string("trashed"), "deletedAt": .string(Self.dateString(Date()))])
    }

    func restoreNote(id: String, expectedServer: String? = nil, expectedUserId: String? = nil) throws -> Note {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        _ = try getNote(id: id)
        try enqueue(entity: "note", id: id, operation: "restore", payload: ["status": .string("active"), "deletedAt": .null])
        return try getNote(id: id)
    }

    func permanentDeleteNote(id: String, expectedServer: String? = nil, expectedUserId: String? = nil) throws {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        _ = try getNote(id: id)
        try enqueue(entity: "note", id: id, operation: "delete", payload: [:])
    }

    func updatePreferences(language: String?, theme: String?, expectedServer: String, expectedUserId: String?) throws {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        guard let userId else { throw CloudStoreError.signedOut }
        var payload: [String: JSONValue] = [:]
        if let language { payload["language"] = .string(language) }
        if let theme { payload["theme"] = .string(theme) }
        try enqueue(entity: "settings", id: userId, operation: "update", payload: payload)
    }

    func listTodos() throws -> [TodoItem] {
        try entities("todo").map { try decodePayload(TodoItem.self, entity: $0) }
            .sorted { $0.dueDate == $1.dueDate ? ($0.dueTime ?? "") < ($1.dueTime ?? "") : $0.dueDate < $1.dueDate }
    }

    func saveTodo(_ todo: TodoItem, creating: Bool = false, expectedServer: String? = nil, expectedUserId: String? = nil) throws {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        if !creating, !entities("todo").contains(where: { $0.entityId == todo.id }) { throw APIError.notFound }
        try enqueue(entity: "todo", id: todo.id, operation: creating ? "create" : "update", payload: Self.payload(todo))
    }

    func deleteTodo(id: String, expectedServer: String? = nil, expectedUserId: String? = nil) throws {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        guard entities("todo").contains(where: { $0.entityId == id }) else { throw APIError.notFound }
        try enqueue(entity: "todo", id: id, operation: "delete", payload: [:])
    }
    func conflicts() -> [ConflictDraft] { snapshot.drafts.sorted { $0.createdAt > $1.createdAt } }

    /// Reapplying a deleted entity creates a new entity ID and preserves the old tombstone.
    func resolveConflict(id: String, keepLocal: Bool) throws {
        guard let draft = snapshot.drafts.first(where: { $0.id == id }) else { return }
        var next = snapshot
        next.drafts.removeAll { $0.id == id }
        if keepLocal {
            let key = "\(draft.entity):\(draft.entityId)"
            let current = [snapshot.entities[key], draft.current].compactMap { $0 }.max { $0.version < $1.version }
            let knownOnServer = (current?.version ?? 0) > 0
            let pendingCreate = next.mutations.contains { $0.key == key && $0.operation == "create" }
            if draft.operation == "delete" {
                if pendingCreate || (knownOnServer && current?.deleted != true) {
                    next.mutations.append(StoredMutation(mutationId: UUID().uuidString.lowercased(), entity: draft.entity,
                                                          entityId: draft.entityId, operation: "delete",
                                                          baseVersion: pendingCreate ? nil : current?.version, payload: [:]))
                } else if !knownOnServer {
                    next.entities.removeValue(forKey: key)
                }
                try commit(next)
                changed()
                return
            }
            let permanentlyDeleted = current?.deleted == true
            // A version-zero placeholder has never been confirmed as a server entity.
            // A queued create still owns this identity; its following edit awaits that acknowledgement.
            let recreate = permanentlyDeleted || (!knownOnServer && !pendingCreate)
            let entityId = permanentlyDeleted ? UUID().uuidString.lowercased() : draft.entityId
            var payload = draft.payload
            payload["id"] = .string(entityId)
            if permanentlyDeleted {
                payload["createdAt"] = .string(Self.dateString(Date()))
                if draft.entity == "note" {
                    payload["status"] = .string("active")
                    payload["deletedAt"] = .null
                }
            }
            payload["updatedAt"] = .string(Self.dateString(Date()))
            next.mutations.append(StoredMutation(mutationId: UUID().uuidString.lowercased(), entity: draft.entity,
                                                  entityId: entityId, operation: recreate ? "create" : "update",
                                                  baseVersion: recreate ? 0 : (pendingCreate ? nil : current?.version), payload: payload))
        }
        try commit(next)
        changed()
    }

    func hasPendingMutation(entity: String, id: String) -> Bool {
        snapshot.mutations.contains { $0.entity == entity && $0.entityId == id }
            || snapshot.drafts.contains { $0.entity == entity && $0.entityId == id }
    }

    func hasConfirmedEntity(entity: String, id: String, expectedServer: String? = nil, expectedUserId: String? = nil) -> Bool {
        guard (try? checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)) != nil else { return false }
        guard let record = snapshot.entities["\(entity):\(id)"], !record.deleted, record.version > 0 else { return false }
        return !hasPendingMutation(entity: entity, id: id)
    }

    /// Legacy reads are cached until the first versioned snapshot becomes available.
    func cacheNotes(_ notes: [Note], expectedServer: String? = nil, expectedUserId: String? = nil) throws {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        var next = snapshot
        for note in notes {
            let key = "note:\(note.id)"
            guard next.entities[key] == nil || next.entities[key]?.version == 0 else { continue }
            next.entities[key] = SyncEntity(entity: "note", entityId: note.id, version: 0, deleted: false, payload: try Self.payload(note))
        }
        try commit(next)
    }

    func overlayNotes(_ incoming: [Note], includeNew: Bool, expectedServer: String? = nil, expectedUserId: String? = nil) throws -> [Note] {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        let local = try listNotes()
        let localByID = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
        let incomingIDs = Set(incoming.map(\.id))
        let createdIDs = Set(snapshot.mutations.filter { $0.entity == "note" && $0.operation == "create" }.map(\.entityId))
        let created = includeNew ? local.filter { createdIDs.contains($0.id) && !incomingIDs.contains($0.id) } : []
        return created + incoming.compactMap { localByID[$0.id] }
    }

    func cachedResponse(_ path: String, expectedServer: String? = nil, expectedUserId: String? = nil) throws -> Data? {
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        return snapshot.cachedResponses[path]
    }

    /// Caller passes the account identity captured before the request began.
    func cacheResponse(_ path: String, data: Data, expectedServer: String, expectedUserId: String?) throws {
        guard expectedUserId != nil else { return }
        try checkAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        var next = snapshot
        next.cachedResponses[path] = data
        try commit(next)
    }

    /// Syncs snapshot pages, ordered changes and one head operation per entity at a time.
    /// A failed response leaves the sent operation on disk with identical ID and content.
    @discardableResult
    func synchronize() async -> Int {
        guard scope != nil, !synchronizing else { return 0 }
        synchronizing = true
        let syncGeneration = generation
        let syncServer = server
        let syncUserId = userId
        defer { synchronizing = false }
        var applied = 0
        do {
            while !snapshot.bootstrapComplete {
                let page = try await APIClient.shared.syncBootstrap(pageToken: snapshot.bootstrapPage, expectedServer: syncServer, expectedUserId: syncUserId)
                try checkGeneration(syncGeneration)
                guard page.protocolVersion == 1 else { throw CloudStoreError.unsupportedProtocol }
                var next = snapshot
                if next.cursor == nil { next.cursor = page.cursor }
                for entity in page.entities { Self.merge(entity, into: &next) }
                next.bootstrapPage = page.nextPage
                next.bootstrapComplete = page.nextPage == nil
                try commit(next)
            }
            try await pullChanges(generation: syncGeneration)
            while !snapshot.mutations.isEmpty {
                let first = snapshot.mutations[0]
                var sending = first
                if !sending.sent {
                    if sending.baseVersion == nil { sending.baseVersion = snapshot.entities[sending.key]?.version ?? 0 }
                    sending.sent = true
                    var next = snapshot
                    next.mutations[0] = sending
                    try commit(next)
                }
                let mutation = SyncMutation(mutationId: sending.mutationId, entity: sending.entity,
                                             entityId: sending.entityId, operation: sending.operation,
                                             baseVersion: sending.baseVersion ?? 0, payload: sending.payload)
                let response = try await APIClient.shared.syncMutations([mutation], expectedServer: syncServer, expectedUserId: syncUserId)
                try checkGeneration(syncGeneration)
                guard response.protocolVersion == 1 else { throw CloudStoreError.unsupportedProtocol }
                guard let result = response.results.first(where: { $0.mutationId == sending.mutationId }) else { throw CloudStoreError.invalidResponse }
                var next = snapshot
                switch result.status {
                case "applied":
                    guard let entity = result.entity else { throw CloudStoreError.invalidResponse }
                    Self.merge(entity, into: &next)
                    next.mutations.removeAll { $0.mutationId == sending.mutationId }
                    // The next unsent edit depends on this acknowledged version.
                    if let index = next.mutations.firstIndex(where: { $0.key == sending.key }), !next.mutations[index].sent {
                        next.mutations[index].baseVersion = entity.version
                    }
                    applied += 1
                case "conflict", "rejected":
                    let localEdits = snapshot.mutations.filter { $0.key == sending.key }
                    let localOperation = localEdits.last?.operation ?? sending.operation
                    let local = localOperation == "delete" ? [:] : (entities(sending.entity).first(where: { $0.entityId == sending.entityId })?.payload ?? sending.payload)
                    let current = result.current ?? snapshot.entities[sending.key]
                    if let current { Self.merge(current, into: &next) }
                    next.drafts.append(ConflictDraft(operation: localOperation, id: sending.mutationId, entity: sending.entity, entityId: sending.entityId,
                                                     payload: local, current: current, message: result.message ?? result.code,
                                                     createdAt: Date()))
                    next.mutations.removeAll { $0.key == sending.key }
                default: throw CloudStoreError.invalidResponse
                }
                try commit(next)
                changed()
            }
            try await pullChanges(generation: syncGeneration)
            try checkGeneration(syncGeneration)
            var next = snapshot
            next.lastSyncedAt = Date()
            try commit(next)
            lastError = nil
            changed()
        } catch {
            if generation == syncGeneration { lastError = error.localizedDescription; changed() }
        }
        return applied
    }

    private func pullChanges(generation syncGeneration: UUID) async throws {
        var more = true
        while more {
            try checkGeneration(syncGeneration)
            let page = try await APIClient.shared.syncChanges(cursor: snapshot.cursor ?? "0", expectedServer: server, expectedUserId: userId)
            try checkGeneration(syncGeneration)
            guard page.protocolVersion == 1 else { throw CloudStoreError.unsupportedProtocol }
            var next = snapshot
            for entity in page.changes { Self.merge(entity, into: &next) }
            next.cursor = page.cursor
            try commit(next)
            more = page.hasMore
        }
        changed()
    }

    private func enqueue(entity: String, id: String, operation: String, payload: [String: JSONValue]) throws {
        try checkAccount()
        var next = snapshot
        let key = "\(entity):\(id)"
        let pending = next.mutations.contains { $0.key == key }
        let base: Int? = operation == "create" ? 0 : (pending ? nil : next.entities[key].flatMap { $0.version > 0 ? $0.version : nil })
        next.mutations.append(StoredMutation(mutationId: UUID().uuidString.lowercased(), entity: entity, entityId: id,
                                              operation: operation, baseVersion: base, payload: payload))
        try commit(next)
        changed()
    }

    private func checkAccount(expectedServer: String? = nil, expectedUserId: String? = nil) throws {
        guard scope != nil else { throw CloudStoreError.signedOut }
        if let expectedServer, expectedServer != server { throw CloudStoreError.accountChanged }
        if let expectedUserId, expectedUserId != userId { throw CloudStoreError.accountChanged }
    }

    private func checkGeneration(_ expected: UUID) throws {
        guard generation == expected else { throw CloudStoreError.accountChanged }
    }

    private static func merge(_ entity: SyncEntity, into snapshot: inout CloudSnapshot) {
        guard (snapshot.entities[entity.key]?.version ?? -1) <= entity.version else { return }
        snapshot.entities[entity.key] = entity
        // Response-shaped caches are read only when the network is unavailable.
        // Clear them on a versioned change so reports/chat deletions cannot reappear.
        if entity.deleted {
            let kindPaths: [String: String] = ["note": "/api/notes", "todo": "/api/todos", "tag": "/api/tags", "dailyReport": "/api/reports", "newloreReport": "/api/newlore/reports", "highlight": "/api/newlore/reports", "chatSession": "/api/chat-sessions", "chatMessage": "/api/chat-sessions", "settings": "/api/settings"]
            if let prefix = kindPaths[entity.entity] { snapshot.cachedResponses = snapshot.cachedResponses.filter { !$0.key.hasPrefix(prefix) } }
        }
    }

    private func decodePayload<T: Decodable>(_ type: T.Type, entity: SyncEntity) throws -> T {
        var payload = entity.payload
        payload["id"] = .string(entity.entityId)
        return try Self.decoder().decode(type, from: Self.encoder().encode(payload))
    }

    static func payload<T: Encodable>(_ value: T) throws -> [String: JSONValue] {
        try JSONDecoder().decode([String: JSONValue].self, from: encoder().encode(value))
    }

    private static func dateString(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
    private static func encoder() -> JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
    private static func decoder() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601WithOptionalFractional; return d }

    /// Disk replacement completes before the in-memory transaction becomes visible.
    private func commit(_ next: CloudSnapshot) throws {
        guard let fileURL else { throw CloudStoreError.signedOut }
        let data = try Self.encoder().encode(next)
        #if os(iOS)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: fileURL, options: .atomic)
        #endif
        snapshot = next
    }

    private func changed() {
        Task { @MainActor in NotificationCenter.default.post(name: .cloudDataChanged, object: nil) }
    }
}
