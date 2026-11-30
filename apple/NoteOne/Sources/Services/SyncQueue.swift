import Foundation
import CryptoKit
import ImageIO

/// Captures remain here until their stable note identifier is confirmed by the server.
actor SyncQueue {
    static let shared = SyncQueue()
    private static let appGroupId = "group.com.noteone.app"
    private let root: URL
    private var activeAccount: Account?
    private var generation = UUID()
    private var partitions: [Account: CapturePartition] = [:]
    private var isFlushing = false
    private var lastSyncError: String?
    private var lastSyncedAt: Date?

    private struct Account: Hashable, Sendable {
        let server: String
        let userId: String
    }

    private struct CapturePartition: Codable {
        var captures: [PendingCapture] = []
        var completedCaptureIds: Set<String> = []
    }

    private struct PendingCapture: Codable {
        let captureId: String
        let noteId: String
        var request: CreateNoteRequest
        let fileName: String?
        var remoteURL: String?
        var persistedNote = false
    }

    private struct ShareCapture: Decodable {
        let server: String
        let userId: String
        let captureId: String
        let content: String
        let contentType: String
        let sourceUrl: String?
        let imagePath: String?
    }

    /// Resolves storage without touching legacy unassigned queue files.
    private init() {
        let fm = FileManager.default
        root = Self.storageDirectory(
            applicationSupportDirectory: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
            appGroupContainer: { fm.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupId) }
        )
    }

    /// Uses the iOS shared container and the macOS application support directory.
    static func storageDirectory(applicationSupportDirectory: URL, appGroupContainer: () -> URL?) -> URL {
        #if os(iOS)
        if let container = appGroupContainer() {
            return container.appendingPathComponent("NoteOne", isDirectory: true)
        }
        #endif
        return applicationSupportDirectory.appendingPathComponent("NoteOne", isDirectory: true)
    }

    /// Loads only this account's captures; another account's files stay in place.
    func activate(server: String, userId: String) async {
        let account = Account(server: Self.normalizedServer(server), userId: userId)
        guard !account.server.isEmpty, !userId.isEmpty else {
            deactivate()
            return
        }
        if activeAccount != account {
            generation = UUID()
            activeAccount = account
            lastSyncError = nil
            lastSyncedAt = nil
            NotificationCenter.default.post(name: .authenticatedImageContextChanged, object: nil)
        }
        do {
            try load(account)
            try drainSharedPending(for: account)
        } catch {
            lastSyncError = error.localizedDescription
        }
    }

    /// Detaches the account while keeping every durable capture and image.
    func deactivate() {
        generation = UUID()
        activeAccount = nil
        lastSyncError = nil
        lastSyncedAt = nil
        NotificationCenter.default.post(name: .authenticatedImageContextChanged, object: nil)
    }

    /// Imports explicitly attributed shares after account activation.
    func warmUp() {
        guard let account = activeAccount else { return }
        do {
            try load(account)
            try drainSharedPending(for: account)
        } catch {
            lastSyncError = error.localizedDescription
        }
    }

    /// Persists an attributed text capture before any network work.
    @discardableResult
    func enqueue(_ request: CreateNoteRequest, expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> String {
        let account = try await currentAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        let captureId = UUID().uuidString.lowercased()
        try append(PendingCapture(captureId: captureId, noteId: captureId, request: request, fileName: nil), to: account)
        return captureId
    }

    /// Writes normalized PNG bytes and an atomic account-scoped record before upload.
    @discardableResult
    func enqueueImage(data: Data, caption: String, contentType: String = "image", expectedServer: String? = nil, expectedUserId: String? = nil) async throws -> String {
        let account = try await currentAccount(expectedServer: expectedServer, expectedUserId: expectedUserId)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        let captureId = UUID().uuidString.lowercased()
        let fileName = "\(captureId).png"
        let directory = imageDirectory(for: account)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(fileName)
        try (png as Data).write(to: file, options: .atomic)
        do {
            let request = CreateNoteRequest(
                content: caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "[图片]" : caption,
                contentType: contentType
            )
            try append(PendingCapture(captureId: captureId, noteId: captureId, request: request, fileName: fileName), to: account)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        return captureId
    }

    /// Reports whether this account's capture still awaits cloud confirmation.
    func isPending(captureId: String) -> Bool {
        guard let account = activeAccount else { return false }
        return partitions[account]?.captures.contains { $0.captureId == captureId } ?? false
    }

    /// Uploads each file once and retains it until the repository confirms the note.
    @discardableResult
    func flush() async -> Int {
        guard !isFlushing, let account = activeAccount else { return 0 }
        isFlushing = true
        defer { isFlushing = false }
        let sessionGeneration = generation
        var synced = 0
        lastSyncError = nil
        do {
            try load(account)
            try drainSharedPending(for: account)
            let captureIds = partitions[account]?.captures.map(\.captureId) ?? []
            for captureId in captureIds {
                guard activeAccount == account, generation == sessionGeneration else { break }
                guard var item = partitions[account]?.captures.first(where: { $0.captureId == captureId }) else { continue }
                do {
                    try await requireContext(account)
                    if let fileName = item.fileName, item.remoteURL == nil {
                        let data = try Data(contentsOf: imageDirectory(for: account).appendingPathComponent(fileName))
                        let remoteURL = try await APIClient.shared.uploadImage(
                            data: data, mimeType: "image/png", fileName: fileName,
                            expectedServer: account.server, expectedUserId: account.userId
                        )
                        item.remoteURL = remoteURL
                        item.request.sourceUrl = remoteURL
                        try replace(item, in: account)
                        if let url = URL(string: remoteURL) {
                            try? await AuthenticatedImageCache.shared.store(data, url: url, server: account.server, userId: account.userId)
                        }
                    }
                    guard activeAccount == account, generation == sessionGeneration else { break }
                    if !item.persistedNote {
                        _ = try await CloudRepository.shared.createNote(
                            item.request, id: item.noteId, expectedServer: account.server, expectedUserId: account.userId
                        )
                        item.persistedNote = true
                        try replace(item, in: account)
                    }
                    guard activeAccount == account, generation == sessionGeneration else { break }
                    try await requireContext(account)
                    let confirmed = await CloudRepository.shared.hasConfirmedEntity(entity: "note", id: item.noteId, expectedServer: account.server, expectedUserId: account.userId)
                    guard activeAccount == account, generation == sessionGeneration else { break }
                    if confirmed {
                        var partition = partitions[account] ?? CapturePartition()
                        partition.captures.removeAll { $0.captureId == captureId }
                        partition.completedCaptureIds.insert(captureId)
                        try persist(partition, for: account)
                        partitions[account] = partition
                        if let fileName = item.fileName {
                            try? FileManager.default.removeItem(at: imageDirectory(for: account).appendingPathComponent(fileName))
                        }
                        synced += 1
                    }
                } catch {
                    guard activeAccount == account, generation == sessionGeneration else { break }
                    lastSyncError = error.localizedDescription
                }
            }
        } catch {
            if activeAccount == account, generation == sessionGeneration { lastSyncError = error.localizedDescription }
        }
        if synced > 0, activeAccount == account, generation == sessionGeneration { lastSyncedAt = Date() }
        return synced
    }

    var pendingCount: Int {
        guard let account = activeAccount else { return 0 }
        return partitions[account]?.captures.count ?? 0
    }

    /// Exposes status for the active account only.
    func status() -> SyncStatus {
        SyncStatus(pendingCount: pendingCount, lastError: lastSyncError, lastSyncedAt: lastSyncedAt)
    }

    /// Rejects capture writes while account activation and API credentials disagree.
    private func currentAccount(expectedServer: String?, expectedUserId: String?) async throws -> Account {
        guard let account = activeAccount,
              expectedServer.map({ Self.normalizedServer($0) == account.server }) ?? true,
              expectedUserId.map({ $0 == account.userId }) ?? true else { throw APIError.unauthorized }
        let sessionGeneration = generation
        try await requireContext(account)
        guard activeAccount == account, generation == sessionGeneration else { throw APIError.unauthorized }
        try load(account)
        return account
    }

    /// Checks the request's captured account at each asynchronous boundary.
    private func requireContext(_ account: Account) async throws {
        let context = await APIClient.shared.activeContext()
        guard Self.normalizedServer(context.server) == account.server, context.userId == account.userId else {
            throw APIError.unauthorized
        }
    }

    /// Reads only explicit account partitions and leaves unassigned legacy JSON untouched.
    private func load(_ account: Account) throws {
        guard partitions[account] == nil else { return }
        let file = queueURL(for: account)
        if FileManager.default.fileExists(atPath: file.path) {
            partitions[account] = try JSONDecoder().decode(CapturePartition.self, from: Data(contentsOf: file))
        } else {
            partitions[account] = CapturePartition()
        }
    }

    /// Commits the record before exposing it in the actor's in-memory queue.
    private func append(_ capture: PendingCapture, to account: Account) throws {
        var partition = partitions[account] ?? CapturePartition()
        guard !partition.completedCaptureIds.contains(capture.captureId),
              !partition.captures.contains(where: { $0.captureId == capture.captureId }) else { return }
        partition.captures.append(capture)
        try persist(partition, for: account)
        partitions[account] = partition
    }

    /// Saves upload and note-submission acknowledgements before the next stage.
    private func replace(_ capture: PendingCapture, in account: Account) throws {
        var partition = partitions[account] ?? CapturePartition()
        guard let index = partition.captures.firstIndex(where: { $0.captureId == capture.captureId }) else { return }
        partition.captures[index] = capture
        try persist(partition, for: account)
        partitions[account] = partition
    }

    /// Atomically rewrites the single partition document.
    private func persist(_ partition: CapturePartition, for account: Account) throws {
        let file = queueURL(for: account)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(partition).write(to: file, options: .atomic)
    }

    /// Imports one attributed record, preserving the source until its queue entry is durable.
    private func importShare(_ entry: ShareCapture, for account: Account) throws -> Bool {
        guard Self.normalizedServer(entry.server) == account.server, entry.userId == account.userId,
              UUID(uuidString: entry.captureId) != nil else { return false }
        let id = entry.captureId.lowercased()
        let partition = partitions[account] ?? CapturePartition()
        if partition.completedCaptureIds.contains(id) || partition.captures.contains(where: { $0.captureId == id }) { return true }
        let imagePath = entry.imagePath.flatMap { $0.isEmpty ? nil : $0 }
        if let imagePath {
            guard imagePath == (imagePath as NSString).lastPathComponent, imagePath != ".", imagePath != ".." else {
                throw CocoaError(.fileReadInvalidFileName)
            }
            let directory = imageDirectory(for: account)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try Data(contentsOf: root.appendingPathComponent("share-images").appendingPathComponent(imagePath))
            try data.write(to: directory.appendingPathComponent(imagePath), options: .atomic)
        }
        let request = CreateNoteRequest(
            content: entry.content.isEmpty && imagePath != nil ? "[图片]" : entry.content,
            contentType: imagePath != nil ? "image" : entry.contentType,
            sourceUrl: imagePath == nil ? entry.sourceUrl.flatMap { $0.isEmpty ? nil : $0 } : nil
        )
        try append(PendingCapture(captureId: id, noteId: id, request: request, fileName: imagePath), to: account)
        if let imagePath { try? FileManager.default.removeItem(at: root.appendingPathComponent("share-images").appendingPathComponent(imagePath)) }
        return true
    }

    /// Consumes current-account files and leaves other accounts and legacy entries intact.
    private func drainSharedPending(for account: Account) throws {
        #if os(iOS)
        let directory = root.appendingPathComponent("share-captures", isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) {
            for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where file.pathExtension == "json" {
                guard let entry = try? JSONDecoder().decode(ShareCapture.self, from: Data(contentsOf: file)) else { continue }
                do {
                    if try importShare(entry, for: account) { try FileManager.default.removeItem(at: file) }
                } catch {
                    lastSyncError = error.localizedDescription
                }
            }
        }
        guard let defaults = UserDefaults(suiteName: Self.appGroupId),
              let legacy = defaults.array(forKey: "pendingNotes") as? [[String: String]] else { return }
        var retained: [[String: String]] = []
        for entry in legacy {
            guard let data = try? JSONEncoder().encode(entry),
                  let capture = try? JSONDecoder().decode(ShareCapture.self, from: data) else {
                retained.append(entry)
                continue
            }
            do {
                if try !importShare(capture, for: account) { retained.append(entry) }
            } catch {
                retained.append(entry)
                lastSyncError = error.localizedDescription
            }
        }
        defaults.set(retained, forKey: "pendingNotes")
        #endif
    }

    /// Derives filesystem-safe account partitions from the exact service and user identity.
    private func accountDirectory(for account: Account) -> URL {
        root.appendingPathComponent("accounts", isDirectory: true)
            .appendingPathComponent(Self.digest(account.server), isDirectory: true)
            .appendingPathComponent(Self.digest(account.userId), isDirectory: true)
    }

    /// Locates the account's atomic capture document.
    private func queueURL(for account: Account) -> URL {
        accountDirectory(for: account).appendingPathComponent("capture_queue.json")
    }

    /// Locates this account's retained capture files.
    private func imageDirectory(for account: Account) -> URL {
        accountDirectory(for: account).appendingPathComponent("capture-images", isDirectory: true)
    }

    /// Treats a trailing service slash consistently across account paths.
    private static func normalizedServer(_ value: String) -> String {
        value.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Encodes arbitrary account identifiers as filesystem-safe components.
    private static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

struct SyncStatus: Sendable {
    let pendingCount: Int
    let lastError: String?
    let lastSyncedAt: Date?
}
