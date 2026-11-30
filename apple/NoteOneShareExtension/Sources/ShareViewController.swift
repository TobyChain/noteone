import UIKit
import SwiftUI
import UniformTypeIdentifiers

class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()

        let hostingController = UIHostingController(rootView: ShareView(
            extensionContext: extensionContext
        ))

        addChild(hostingController)
        view.addSubview(hostingController.view)
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        hostingController.didMove(toParent: self)
    }
}

struct ShareView: View {
    let extensionContext: NSExtensionContext?
    @State private var content = ""
    @State private var sourceUrl = ""
    @State private var contentType = "text"
    @State private var imageData: Data?
    @State private var isSaving = false
    @State private var isLoading = true
    @State private var captureAccount: ShareAccount?
    @State private var saveError: String?
    private let captureId = UUID().uuidString.lowercased()

    var body: some View {
        NavigationView {
            VStack(spacing: 16) {
                if captureAccount == nil {
                    Label("请打开壹识登录后再分享", systemImage: "person.crop.circle.badge.exclamationmark")
                        .foregroundStyle(.secondary)
                }
                if let saveError {
                    Text(saveError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if isLoading {
                    ProgressView("正在读取内容...")
                } else {
                    if let data = imageData, let uiImage = UIImage(data: data) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 160)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    TextEditor(text: $content)
                        .frame(minHeight: 120)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.secondary.opacity(0.3))
                        )

                    if !sourceUrl.isEmpty {
                        HStack {
                            Image(systemName: "link")
                                .foregroundStyle(.secondary)
                            Text(sourceUrl)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    HStack {
                        Label(contentType, systemImage: iconForType(contentType))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            }
            .padding()
            .navigationTitle("顺手记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { cancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled((content.isEmpty && imageData == nil) || isSaving || isLoading || captureAccount == nil)
                        .bold()
                }
            }
        }
        .task {
            captureAccount = activeAccount()
            await extractContent()
        }
    }

    private func extractContent() async {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            isLoading = false
            return
        }

        for item in items {
            guard let attachments = item.attachments else { continue }

            for attachment in attachments {
                if attachment.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = try? await attachment.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                        sourceUrl = url.absoluteString
                        contentType = "link"
                        if content.isEmpty {
                            content = url.absoluteString
                        }
                    }
                } else if attachment.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let text = try? await attachment.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                        content = text
                        contentType = "text"
                    }
                } else if attachment.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    contentType = "image"
                    if let data = try? await loadData(from: attachment, typeIdentifier: UTType.image.identifier) {
                        imageData = data
                    } else if let url = try? await attachment.loadItem(forTypeIdentifier: UTType.image.identifier) as? URL,
                              let data = try? Data(contentsOf: url) {
                        imageData = data
                    }
                }
            }

            if let attributedContent = item.attributedContentText {
                if content.isEmpty {
                    content = attributedContent.string
                }
            }
        }

        isLoading = false
    }

    private func loadData(from provider: NSItemProvider, typeIdentifier: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: CocoaError(.fileReadUnknown))
                }
            }
        }
    }

    /// Records the account visible when the share sheet opened.
    private func activeAccount() -> ShareAccount? {
        guard let defaults = UserDefaults(suiteName: "group.com.noteone.app"),
              let server = defaults.string(forKey: "cloudActiveServer"), !server.isEmpty,
              let userId = defaults.string(forKey: "cloudActiveUserID"), !userId.isEmpty else {
            return nil
        }
        return ShareAccount(server: server, userId: userId)
    }

    /// Completes only after the image and its account-scoped capture record are durable.
    private func save() {
        guard let account = captureAccount, activeAccount() == account else {
            captureAccount = nil
            saveError = "账号已变化，请打开壹识登录后重新分享"
            return
        }
        isSaving = true
        saveError = nil
        do {
            let fm = FileManager.default
            guard let container = fm.containerURL(forSecurityApplicationGroupIdentifier: "group.com.noteone.app") else {
                throw CocoaError(.fileNoSuchFile)
            }
            let root = container.appendingPathComponent("NoteOne", isDirectory: true)
            let captures = root.appendingPathComponent("share-captures", isDirectory: true)
            try fm.createDirectory(at: captures, withIntermediateDirectories: true)
            var entry = ShareCapture(
                server: account.server, userId: account.userId, captureId: captureId,
                content: content, contentType: contentType, sourceUrl: sourceUrl, imagePath: nil
            )
            if let imageData {
                entry.contentType = "image"
                entry.imagePath = try persistImage(imageData, captureId: captureId, root: root)
            }
            try JSONEncoder().encode(entry).write(
                to: captures.appendingPathComponent("\(captureId).json"), options: .atomic
            )
            extensionContext?.completeRequest(returningItems: nil)
        } catch {
            isSaving = false
            saveError = "保存失败：" + error.localizedDescription
        }
    }

    /// Uses the capture identifier for retries and normalizes every stored image to PNG.
    private func persistImage(_ data: Data, captureId: String, root: URL) throws -> String {
        guard let pngData = UIImage(data: data)?.pngData() else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let dir = root.appendingPathComponent("share-images", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileName = "\(captureId).png"
        try pngData.write(to: dir.appendingPathComponent(fileName), options: .atomic)
        return fileName
    }

    /// Dismisses the extension without creating a capture.
    private func cancel() {
        extensionContext?.cancelRequest(withError: NSError(
            domain: "com.noteone.app.share", code: 0
        ))
    }

    private func iconForType(_ type: String) -> String {
        switch type {
        case "image": return "photo"
        case "video": return "video"
        case "link": return "link"
        default: return "doc.text"
        }
    }
}

private struct ShareAccount: Equatable {
    let server: String
    let userId: String
}

private struct ShareCapture: Codable {
    let server: String
    let userId: String
    let captureId: String
    let content: String
    var contentType: String
    let sourceUrl: String
    var imagePath: String?
}
