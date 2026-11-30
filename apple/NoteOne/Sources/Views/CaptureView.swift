import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension Notification.Name {
    static let noteCreated = Notification.Name("noteCreated")
    static let captureEditorFocusRequested = Notification.Name("captureEditorFocusRequested")
}

struct CaptureView: View {
    @State private var content = ""
    @State private var sourceUrl = ""
    @State private var imageData: Data?
    @State private var isSaving = false
    @State private var showSuccess = false
    @State private var showEmptyHint = false
    @State private var captureError: String?
    @State private var captureNotice: String?
    @State private var queuedForSync = false
    @State private var captureServer: String?
    @State private var captureUserId: String?
    @State private var captureContextInvalid = false
    @State private var isDropTargeted = false
    @FocusState private var editorIsFocused: Bool
    @Environment(\.dismiss) private var dismiss
    var initialContent: String?
    var initialSourceUrl: String?
    var initialSourceTitle: String?
    var initialImageData: Data?
    var initialNotice: String? = nil
    /// When false, the editor does NOT prefill from the system clipboard on appear.
    /// The hotkey panel sets this — its captured payload arrives asynchronously a beat
    /// after the view is visible, and an eager clipboard paste would win the race and
    /// block the real selection from landing.
    var allowsClipboardFallback = true
    var onDismiss: (() -> Void)?

    private var isURLContent: Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")
    }

    private var canSave: Bool {
        !isSaving && captureServer != nil && captureUserId != nil && !captureContextInvalid
    }

    var body: some View {
        ZStack {
            contentView
                #if os(macOS)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(nsColor: .windowBackgroundColor))
                        .shadow(color: .black.opacity(0.15), radius: 20, x: 0, y: 8)
                )
                #endif

            if showSuccess {
                successOverlay
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        #if os(macOS)
        .frame(width: 460)
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: showSuccess)
        .animation(.easeInOut(duration: 0.2), value: showEmptyHint)
        #else
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: showSuccess)
        .animation(.easeInOut(duration: 0.2), value: showEmptyHint)
        #endif
    }

    private var contentView: some View {
        VStack(spacing: 0) {
            header

            if let data = imageData {
                imagePreview(data)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            }

            textEditorArea
                .padding(.horizontal, 16)
                .padding(.top, 12)

            if isURLContent && !isSaving {
                HStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(L("正在抓取...", "Fetching..."))
                        .font(.caption)
                        .foregroundStyle(Color.inkTertiary)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
            }

            if showEmptyHint {
                HStack(spacing: 4) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.warning)
                    Text(L("请输入内容后再保存", "Please enter some content before saving"))
                        .font(.caption)
                        .foregroundStyle(Color.warning)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .transition(.opacity)
            }

            if let captureError = captureError {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.danger)
                    Text(captureError)
                        .font(.caption)
                        .foregroundStyle(Color.danger)
                    Spacer()
                    Button {
                        self.captureError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.inkTertiary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .transition(.opacity)
            }

            if let captureNotice {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.warning)
                    Text(captureNotice)
                        .font(.caption)
                        .foregroundStyle(Color.inkSecondary)
                    Spacer()
                    #if os(macOS)
                    Button(L("打开权限设置", "Open Settings")) {
                        PermissionCoordinator.shared.openAccessibilitySettings()
                    }
                    .buttonStyle(.link)
                    #endif
                    Button { self.captureNotice = nil } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.inkTertiary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
            }

            if queuedForSync {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Color.accent)
                    Text(L("已保存在本机，联网后继续同步", "Saved on this device; sync will continue when connected"))
                        .font(.caption).foregroundStyle(Color.inkSecondary)
                }
                .padding(.horizontal, 16).padding(.top, 4)
            }

            sourceUrlField
                .padding(.horizontal, 16)
                .padding(.top, 8)

            bottomBar
                .padding(16)
        }
        .padding(.bottom, 8)
        #if os(iOS)
        .padding(.horizontal, 4)
        #endif
        .navigationTitle(L("记一条", "Capture"))
        .onDrop(of: [.image, .url, .plainText], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .onAppear { handleInitialPayload() }
        .task {
            guard captureServer == nil, !captureContextInvalid else { return }
            let context = await APIClient.shared.activeContext()
            guard !captureContextInvalid, let userId = context.userId else {
                captureError = L("请先登录后保存", "Sign in before saving")
                return
            }
            captureServer = context.server
            captureUserId = userId
        }
        .onReceive(NotificationCenter.default.publisher(for: .authenticatedImageContextChanged).receive(on: RunLoop.main)) { _ in
            captureContextInvalid = true
            captureError = L("账号已变化，请重新打开顺手记", "The account changed; reopen Capture")
        }
        .onReceive(NotificationCenter.default.publisher(for: .droppedPayloadReady)) { _ in
            Task { await consumeDropPayload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .captureEditorFocusRequested)) { _ in
            editorIsFocused = true
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "note.text.badge.plus")
                .font(.system(size: 14))
                .foregroundStyle(Color.accent)
            Text(L("添加到往事", "Add to OldEcho"))
                .font(.subheadline.bold())
                .foregroundStyle(Color.ink)
            Spacer()
            if !sourceUrl.isEmpty {
                Text(sourceUrl)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Color.inkTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 120)
            }
            #if os(macOS)
            if let onDismiss {
                Button { onDismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.inkTertiary)
                }
                .buttonStyle(.plain)
                .help(L("关闭", "Close"))
            }
            #endif
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: - Text Editor

    @ViewBuilder
    private var textEditorArea: some View {
        #if os(macOS)
        TextField(
            "",
            text: $content,
            prompt: Text(L("粘贴链接、输入文本或拖拽内容到这里...", "Paste a URL, type text, or drag content here..."))
                .foregroundStyle(Color.inkTertiary),
            axis: .vertical
        )
        .focused($editorIsFocused)
        .textFieldStyle(.plain)
        .font(.body)
        .lineLimit(5...10)
        .frame(minHeight: 100, alignment: .topLeading)
        .padding(10)
        .background(textEditorBackground)
        #else
        ZStack(alignment: .topLeading) {
            if content.isEmpty {
                Text(L("粘贴链接、输入文本或拖拽内容到这里...", "Paste a URL, type text, or drag content here..."))
                    .foregroundStyle(Color.inkTertiary)
                    .font(.body)
                    .padding(.top, 8)
                    .padding(.leading, 12)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $content)
                .scrollContentBackground(.hidden)
                .font(.body)
                .frame(minHeight: 100)
        }
        .padding(4)
        .background(textEditorBackground)
        #endif
    }

    private var textEditorBackground: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.canvasSecondary.opacity(0.6))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isDropTargeted ? Color.accent : Color.hairline,
                            lineWidth: isDropTargeted ? 2 : 1)
            )
    }

    // MARK: - Source URL field

    private var sourceUrlField: some View {
        HStack(spacing: 6) {
            Image(systemName: "link")
                .font(.caption)
                .foregroundStyle(Color.inkTertiary)
            TextField(L("来源链接（可选）", "Source URL (optional)"), text: $sourceUrl)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.canvasSecondary.opacity(0.4))
        )
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        HStack {
            #if os(macOS)
            Button(L("取消", "Cancel")) { onDismiss?() }
                .keyboardShortcut(.escape)
                .buttonStyle(.plain)
                .foregroundStyle(Color.inkSecondary)
            #endif

            Spacer()

            Button(action: save) {
                if isSaving {
                    ProgressView().controlSize(.small)
                } else {
                    Label(L("保存", "Save"), systemImage: "square.and.arrow.down")
                        .font(.subheadline.bold())
                }
            }
            #if os(macOS)
            .keyboardShortcut(.return)
            #endif
            .disabled(!canSave)
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
        }
    }

    // MARK: - Success overlay

    private var successOverlay: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(Color.success)
            Text(queuedForSync ? L("已保存在本机", "Saved on this device") : L("已保存到往事", "Saved to OldEcho"))
                .font(.headline)
                .foregroundStyle(Color.ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(macOS)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(.ultraThinMaterial)
        )
        #else
        .background(.ultraThinMaterial)
        #endif
    }

    // MARK: - Image preview

    @ViewBuilder
    private func imagePreview(_ data: Data) -> some View {
        Group {
            #if os(macOS)
            if let img = NSImage(data: data) {
                Image(nsImage: img).resizable().scaledToFit()
            }
            #else
            if let img = UIImage(data: data) {
                Image(uiImage: img).resizable().scaledToFit()
            }
            #endif
        }
        .frame(maxHeight: 140)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .topTrailing) {
            Button {
                imageData = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.white, .black.opacity(0.5))
            }
            .buttonStyle(.plain)
            .padding(6)
        }
    }

    // MARK: - Actions

    private func handleInitialPayload() {
        captureNotice = initialNotice
        if let data = initialImageData { imageData = data }
        if let text = initialContent, !text.isEmpty {
            content = text
        } else if imageData == nil && allowsClipboardFallback {
            pasteFromClipboard()
        }
        if let url = initialSourceUrl, !url.isEmpty { sourceUrl = url }
        if let title = initialSourceTitle, !title.isEmpty, !content.isEmpty {
            content = "[\(title)]\n\n\(content)"
        }
        Task { await consumeDropPayload() }
        #if os(macOS)
        if allowsClipboardFallback { editorIsFocused = true }
        #endif
    }

    private func consumeDropPayload() async {
        guard let pending = await DropPayloadStore.shared.consume() else { return }
        await MainActor.run {
            // Never clobber something the user already typed — the hotkey panel delivers
            // its captured payload asynchronously, a beat after the editor is visible.
            if let data = pending.imageData { imageData = data }
            if let text = pending.text, !text.isEmpty, content.isEmpty { content = text }
            if let src = pending.sourceUrl, !src.isEmpty, sourceUrl.isEmpty { sourceUrl = src }
            editorIsFocused = true
        }
    }

    private func pasteFromClipboard() {
        #if os(macOS)
        let pb = NSPasteboard.general
        if let text = pb.string(forType: .string), content.isEmpty {
            content = text
        }
        if imageData == nil {
            if let png = pb.data(forType: .png) {
                imageData = png
            } else if let tiff = pb.data(forType: .tiff), let png = NSImage(data: tiff)?.pngData() {
                imageData = png
            }
        }
        #endif
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data else { return }
                Task { @MainActor in self.imageData = data }
            }
            return true
        }
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        if self.sourceUrl.isEmpty { self.sourceUrl = url.absoluteString }
                        if self.content.isEmpty { self.content = url.absoluteString }
                    }
                }
                return true
            }
            if provider.canLoadObject(ofClass: String.self) {
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    guard let text else { return }
                    Task { @MainActor in if self.content.isEmpty { self.content = text } }
                }
                return true
            }
        }
        return false
    }

    private func save() {
        // Show hint when content is empty and no image is attached
        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && imageData == nil {
            withAnimation { showEmptyHint = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                withAnimation { showEmptyHint = false }
            }
            return
        }
        isSaving = true
        captureError = nil
        queuedForSync = false
        let caption = content
        let droppedImage = imageData
        let urlField = sourceUrl

        guard let server = captureServer, let userId = captureUserId, !captureContextInvalid else {
            isSaving = false
            captureError = L("请先登录后保存", "Sign in before saving")
            return
        }

        Task {
            do {
                if let droppedImage {
                    let hasText = !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    _ = try await SyncQueue.shared.enqueueImage(
                        data: droppedImage, caption: caption, contentType: hasText ? "mixed" : "image",
                        expectedServer: server, expectedUserId: userId
                    )
                    queuedForSync = true
                    Task {
                        _ = await SyncQueue.shared.flush()
                        NotificationCenter.default.post(name: .noteCreated, object: nil)
                    }
                } else {
                    let request = CreateNoteRequest(
                        content: caption, sourceUrl: urlField.isEmpty ? nil : urlField
                    )
                    let saved = try await APIClient.shared.createNote(
                        request, expectedServer: server, expectedUserId: userId
                    )
                    queuedForSync = !(await CloudRepository.shared.hasConfirmedEntity(entity: "note", id: saved.id, expectedServer: server, expectedUserId: userId))
                }
                NotificationCenter.default.post(name: .noteCreated, object: nil)
            } catch {
                captureError = L("保存失败: ", "Save failed: ") + error.localizedDescription
            }
            isSaving = false
            if captureError == nil {
                withAnimation { showSuccess = true }
                content = ""
                sourceUrl = ""
                imageData = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    onDismiss?()
                }
            }
        }
    }
}

#if os(macOS)
private extension NSImage {
    func pngData() -> Data? {
        guard let tiff = tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
#endif
