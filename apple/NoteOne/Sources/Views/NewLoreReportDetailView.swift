import SwiftUI
import WebKit
import AppKit

private enum AddToNotesState: Equatable {
    case idle
    case saving
    case success
    case failed(String)
    case noSelection
}

/// Each selection owns one cancellable request and only its current document.
struct NewLoreReader: View {
    let date: String
    let revision: Int
    let onBack: () -> Void
    @State private var html: String?
    @State private var loadError: String?
    @State private var retry = 0

    var body: some View {
        Group {
            if let loadError {
                ErrorStateView(message: loadError, retryTitle: L("重试", "Retry")) {
                    retry += 1
                }
            } else if let html {
                NewLoreReportDetailView(htmlContent: html, date: date, onBack: onBack)
            } else {
                ProgressView(L("加载日报…", "Loading report…"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: [revision, retry]) {
            loadError = nil
            do {
                let report = try await APIClient.shared.getNewLoreReport(date: date)
                guard !Task.isCancelled else { return }
                guard report.date == date, !report.html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    loadError = L("未取得所选日期的日报正文", "The requested report has no matching content.")
                    return
                }
                html = report.html
            } catch {
                if !Task.isCancelled { loadError = error.localizedDescription }
            }
        }
    }
}

struct NewLoreReportDetailView: View {
    let htmlContent: String
    let date: String
    let onBack: () -> Void

    @State private var webView: WKWebView?
    @State private var addToNotesState: AddToNotesState = .idle

    private var displayDate: String {
        guard date.count == 8, date != "00000000" else { return date == "00000000" ? L("示例", "Example") : date }
        return "\(date.prefix(4))-\(date.dropFirst(4).prefix(2))-\(date.suffix(2))"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    onBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .foregroundStyle(Color.inkTertiary)
                }
                .accessibilityLabel(L("返回日报列表", "Back to reports"))
                Spacer()
                Text(L("新知", "NewLore") + "  " + displayDate)
                    .font(.headline)
                    .foregroundStyle(Color.ink)
                Spacer()
                ReadingThemeMenu()
                Button {
                    addToNotes()
                } label: {
                    Image(systemName: "text.badge.plus")
                        .foregroundStyle(Color.inkTertiary)
                }
                .disabled(addToNotesState == .saving)
                .accessibilityLabel(L("将选中文字添加到往事", "Save selection to OldEcho"))
                .help(L("将选中文字添加到往事", "Save selection to OldEcho"))
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(htmlContent, forType: .html)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .foregroundStyle(Color.inkTertiary)
                }
                .accessibilityLabel(L("复制 HTML", "Copy HTML"))
                .help(L("复制 HTML", "Copy HTML"))
            }
            .padding(.horizontal, DG.sp16)
            .padding(.vertical, DG.sp8)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color.hairline)
                    .frame(height: 0.5)
            }

            GeometryReader { bounds in
                NewLoreWebView(htmlContent: htmlContent) { wv in
                    webView = wv
                }
                .frame(width: bounds.size.width, height: bounds.size.height)
            }
            .overlay(alignment: .bottom) {
                if addToNotesState != .idle {
                    addToNotesBanner
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .navigationBarBackButtonHidden(true)
    }

    @ViewBuilder
    private var addToNotesBanner: some View {
        let (icon, text, color): (String, String, Color) = {
            switch addToNotesState {
            case .saving: return ("arrow.2.circle", L("正在保存到往事…", "Saving to OldEcho…"), Color.accent)
            case .success: return ("checkmark.circle.fill", L("已添加到往事", "Added to OldEcho"), Color.success)
            case .noSelection: return ("exclamationmark.triangle", L("请先在日报中选中文本", "Please select text in the report first"), Color.warning)
            case .failed(let msg): return ("xmark.circle.fill", L("保存失败: ", "Save failed: ") + msg, Color.danger)
            default: return ("", "", .clear)
            }
        }()
        HStack(spacing: DG.sp8) {
            if addToNotesState == .saving {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: icon).foregroundStyle(color)
            }
            Text(text).font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, DG.sp16)
        .padding(.vertical, DG.sp8)
        .background(.ultraThinMaterial)
    }

    private func addToNotes() {
        guard let wv = webView else { return }
        addToNotesState = .saving
        wv.evaluateJavaScript("window.getSelection().toString()") { result, _ in
            let selectedText = (result as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            DispatchQueue.main.async {
                if selectedText.isEmpty {
                    addToNotesState = .noSelection
                    scheduleReset()
                    return
                }
                Task {
                    do {
                        let request = CreateNoteRequest(
                            content: selectedText,
                            sourceApp: "新知"
                        )
                        _ = try await APIClient.shared.createNote(request)
                        await MainActor.run {
                            addToNotesState = .success
                            NotificationCenter.default.post(name: .noteCreated, object: nil)
                            scheduleReset()
                        }
                    } catch {
                        await MainActor.run {
                            addToNotesState = .failed(error.localizedDescription)
                            scheduleReset()
                        }
                    }
                }
            }
        }
    }

    private func scheduleReset() {
        let current = addToNotesState
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            guard addToNotesState == current else { return }
            withAnimation { addToNotesState = .idle }
        }
    }
}

// MARK: - WKWebView with JavaScript enabled (for TOC scroll-spy + text selection)

struct NewLoreWebView: NSViewRepresentable {
    let htmlContent: String
    enum Format { case report, markdown, externalHTML }
    var format: Format = .report
    var preview: ReadingStyle?
    var preferences = ReadingPreferences()
    @Environment(\.colorScheme) private var colorScheme
    var onWebViewReady: ((WKWebView) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = format != .markdown
        if format == .markdown, let script = MarkdownRenderer.script {
            config.userContentController.addUserScript(script)
        }
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        onWebViewReady?(webView)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        var style = preview ?? preferences.value
        style.theme = format == .externalHTML ? .original : style.theme.resolved(in: colorScheme)
        let changed = coordinator.style != style
        if changed {
            coordinator.style = style
            coordinator.css = style.stylesheet(in: colorScheme, preview: preview != nil)
        }
        if coordinator.currentHTML != htmlContent {
            coordinator.currentHTML = htmlContent
            var html = format == .markdown ? MarkdownRenderer.render(markdown: htmlContent) : htmlContent
            // Install the chosen style before first paint. Never edit the stored source.
            coordinator.initialCSS = ""
            if !coordinator.css.isEmpty, let head = html.range(of: "</head>", options: .caseInsensitive) {
                html.insert(contentsOf: "<style data-reader-theme>\(coordinator.css)</style>", at: head.lowerBound)
                coordinator.initialCSS = coordinator.css
            }
            webView.loadHTMLString(html, baseURL: nil)
        } else if changed && !webView.isLoading {
            coordinator.applyTheme(to: webView)
        }
    }

    class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var currentHTML: String?
        var style: ReadingStyle?
        var css = ""
        var initialCSS = ""

        /// Reapply the latest choice if the user changed it during navigation.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if css != initialCSS { applyTheme(to: webView) }
        }

        /// Update only the reader's stylesheet, keeping scroll, selection and source intact.
        func applyTheme(to webView: WKWebView) {
            webView.callAsyncJavaScript("""
                if (!document.head) return;
                const existing = document.head.querySelector('style[data-reader-theme]');
                if (!css) { existing?.remove(); return; }
                const style = existing ?? document.createElement('style');
                style.setAttribute('data-reader-theme', '');
                style.textContent = css;
                if (!style.isConnected) document.head.appendChild(style);
                """, arguments: ["css": css], in: nil, in: .defaultClient, completionHandler: nil)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url,
               url.scheme == "http" || url.scheme == "https" {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url, url.scheme == "http" || url.scheme == "https" {
                NSWorkspace.shared.open(url)
            }
            return nil
        }
    }
}
