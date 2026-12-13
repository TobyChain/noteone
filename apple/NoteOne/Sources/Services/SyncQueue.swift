import Foundation

extension Notification.Name {
    static let syncQueueChanged = Notification.Name("syncQueueChanged")
}

struct SyncQueueStorageError: LocalizedError, Sendable {
    let message: String

    var errorDescription: String? { message }
}

actor SyncQueue {
    static let shared = SyncQueue()

    private let fileURL: URL
    private var queue: [CreateNoteRequest] = []
    private var lastSyncError: String?
    private var lastSyncedAt: Date?
    private var didLoadQueue = false
    private var isFlushing = false

    private init() {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NoteOne", isDirectory: true)
        self.fileURL = dir.appendingPathComponent("sync_queue.json")
    }

    func warmUp() {
        do {
            try ensureQueueLoaded()
        } catch {
            lastSyncError = error.localizedDescription
        }
        publishStatusChange()
    }

    func enqueue(_ request: CreateNoteRequest) throws {
        do {
            try ensureQueueLoaded()
        } catch {
            lastSyncError = error.localizedDescription
            publishStatusChange()
            throw error
        }

        queue.append(request)
        do {
            try saveToDisk()
            lastSyncError = nil
            publishStatusChange()
        } catch {
            queue.removeLast()
            let storageError = makeStorageError(error)
            lastSyncError = storageError.localizedDescription
            publishStatusChange()
            throw storageError
        }
    }

    /// Flush queued notes to the local server. Returns the number synced.
    @discardableResult
    func flush() async -> Int {
        do {
            try ensureQueueLoaded()
        } catch {
            lastSyncError = error.localizedDescription
            publishStatusChange()
            return 0
        }
        guard !isFlushing else { return 0 }

        isFlushing = true
        defer { isFlushing = false }

        var synced = 0
        lastSyncError = nil

        while let item = queue.first {
            do {
                _ = try await APIClient.shared.createNote(item)
            } catch {
                lastSyncError = error.localizedDescription
                break
            }

            queue.removeFirst()
            do {
                try saveToDisk()
                synced += 1
                lastSyncedAt = Date()
            } catch {
                queue.insert(item, at: 0)
                lastSyncError = makeStorageError(error).localizedDescription
                break
            }
        }

        publishStatusChange()
        return synced
    }

    var pendingCount: Int { queue.count }

    func status() -> SyncStatus {
        SyncStatus(pendingCount: pendingCount, lastError: lastSyncError, lastSyncedAt: lastSyncedAt)
    }

    private func ensureQueueLoaded() throws {
        guard !didLoadQueue else { return }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            queue = []
            didLoadQueue = true
            return
        }

        do {
            let data = try Data(contentsOf: fileURL)
            queue = try JSONDecoder().decode([CreateNoteRequest].self, from: data)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            didLoadQueue = true
        } catch {
            throw makeStorageError(error)
        }
    }

    private func saveToDisk() throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder().encode(queue)
        try data.write(to: fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private func makeStorageError(_ error: Error) -> SyncQueueStorageError {
        SyncQueueStorageError(message: L(
            "无法保存离线队列：\(error.localizedDescription)",
            "Could not save the offline queue: \(error.localizedDescription)"
        ))
    }

    private func publishStatusChange() {
        Task { @MainActor in
            NotificationCenter.default.post(name: .syncQueueChanged, object: nil)
        }
    }
}

struct SyncStatus: Sendable {
    let pendingCount: Int
    let lastError: String?
    let lastSyncedAt: Date?
}
