import Foundation
import CryptoKit
import ImageIO
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension Notification.Name {
    static let authenticatedImageContextChanged = Notification.Name("authenticatedImageContextChanged")
}

/// Authenticated image bytes are cached under service, user and resource hashes.
actor AuthenticatedImageCache {
    static let shared = AuthenticatedImageCache()
    private let root: URL

    /// Keeps image files apart from URLSession's shared HTTP cache.
    private init() {
        root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NoteOne", isDirectory: true)
            .appendingPathComponent("authenticated-images", isDirectory: true)
    }

    /// Reads one account's cache and freezes that identity throughout the download.
    func data(url: URL, expectedServer: String, expectedUserId: String) async throws -> Data {
        try await requireContext(server: expectedServer, userId: expectedUserId)
        let resource = try absoluteURL(url, server: expectedServer)
        let file = fileURL(url: resource, server: expectedServer, userId: expectedUserId)
        if FileManager.default.fileExists(atPath: file.path) {
            let cached = try Data(contentsOf: file)
            if isImage(cached) {
                try await requireContext(server: expectedServer, userId: expectedUserId)
                return cached
            }
            try FileManager.default.removeItem(at: file)
        }
        let downloaded = try await APIClient.shared.authenticatedImageData(
            url: resource, expectedServer: expectedServer, expectedUserId: expectedUserId
        )
        try await requireContext(server: expectedServer, userId: expectedUserId)
        try store(downloaded, url: resource, server: expectedServer, userId: expectedUserId)
        return downloaded
    }

    /// Saves successfully uploaded bytes directly into the captured account's cache.
    func store(_ data: Data, url: URL, server: String, userId: String) throws {
        guard !server.isEmpty, !userId.isEmpty else { throw APIError.unauthorized }
        guard isImage(data) else { throw CocoaError(.fileReadCorruptFile) }
        let resource = try absoluteURL(url, server: server)
        let file = fileURL(url: resource, server: server, userId: userId)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    /// Removes only the explicitly selected account's downloaded image cache.
    func clear(server: String, userId: String) async throws {
        guard !server.isEmpty, !userId.isEmpty else { throw APIError.unauthorized }
        let directory = accountDirectory(server: server, userId: userId)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    /// Rejects access when the view's account differs from active API credentials.
    private func requireContext(server: String, userId: String) async throws {
        let context = await APIClient.shared.activeContext()
        guard !userId.isEmpty, normalizedServer(context.server) == normalizedServer(server), context.userId == userId else {
            throw APIError.unauthorized
        }
    }

    /// Resolves same-service relative resource paths against their captured service.
    private func absoluteURL(_ url: URL, server: String) throws -> URL {
        if url.scheme != nil { return url }
        guard let base = URL(string: normalizedServer(server) + "/"),
              let absolute = URL(string: url.absoluteString, relativeTo: base)?.absoluteURL else {
            throw APIError.invalidURL
        }
        return absolute
    }

    /// Validates actual image bytes before storing or displaying them.
    private func isImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 0
    }

    /// Derives all filesystem components from hashes, including external resource URLs.
    private func fileURL(url: URL, server: String, userId: String) -> URL {
        accountDirectory(server: server, userId: userId).appendingPathComponent(digest(url.absoluteString))
    }

    /// Shares one exact account path between download storage and explicit cache clearing.
    private func accountDirectory(server: String, userId: String) -> URL {
        root.appendingPathComponent(digest(normalizedServer(server)), isDirectory: true)
            .appendingPathComponent(digest(userId), isDirectory: true)
    }

    /// Uses the same service spelling for request checks and cache paths.
    private func normalizedServer(_ value: String) -> String {
        value.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Hashes resource identifiers without exposing account data in file names.
    private func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Displays only images belonging to the account captured when the note opened.
struct AuthenticatedImageView: View {
    let url: URL
    let server: String
    let userId: String
    @State private var image: Image?
    @State private var failed = false
    @State private var generation = UUID()

    var body: some View {
        Group {
            if let image {
                image.resizable().scaledToFit()
            } else if failed {
                Label(L("图片加载失败", "Image load failed"), systemImage: "photo")
                    .foregroundStyle(Color.inkTertiary)
            } else {
                ProgressView()
            }
        }
        .task(id: "\(server)|\(userId)|\(url.absoluteString)|\(generation.uuidString)") { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .authenticatedImageContextChanged).receive(on: RunLoop.main)) { _ in
            image = nil
            failed = false
            generation = UUID()
        }
    }

    /// Converts downloaded bytes on the UI actor after verifying the request is still current.
    @MainActor
    private func load() async {
        image = nil
        failed = false
        do {
            let data = try await AuthenticatedImageCache.shared.data(url: url, expectedServer: server, expectedUserId: userId)
            try Task.checkCancellation()
            #if os(macOS)
            guard let platformImage = NSImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
            image = Image(nsImage: platformImage)
            #else
            guard let platformImage = UIImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
            image = Image(uiImage: platformImage)
            #endif
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
