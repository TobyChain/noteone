import SwiftUI

enum ReadingFont: String, CaseIterable {
    case system, serif, mono

    var name: String {
        switch self {
        case .system: L("系统", "System")
        case .serif: L("宋体", "Serif")
        case .mono: L("等宽", "Mono")
        }
    }

    var css: String {
        switch self {
        case .system: "-apple-system, 'PingFang SC', sans-serif"
        case .serif: "Georgia, 'Songti SC', 'STSong', serif"
        case .mono: "'SF Mono', Menlo, 'PingFang SC', monospace"
        }
    }
}

struct ReadingStyle: Equatable {
    var theme = ReadingTheme.automatic
    var font = ReadingFont.system
    var size = 16.0
    var spacing = 1.7
    var width = 840.0

    /// The sample scales column width proportionally; real documents use a maximum in CSS pixels.
    func stylesheet(in scheme: ColorScheme, preview: Bool) -> String {
        guard let palette = theme.resolved(in: scheme).palette else { return "" }
        let column = preview ? "\(width / 10)%" : "\(Int(width))px"
        let inset = preview ? "body:has(> #content) { padding: 22px 18px; }" : ""
        return palette.stylesheet + """

        \(inset)
        .page, body:has(> #content) { max-width:\(column); margin-inline:auto; }
        #content, .report-section, body > section {
          font-family:\(font.css); font-size:\(Int(size))px; line-height:\(spacing); overflow-wrap:anywhere;
        }
        .report-section .lead, .report-section .card > p:not(.meta, .muted, .section-note) {
          font-size:inherit; line-height:inherit;
        }
        #content h1, .report-section > h2 { font-size:1.6em; }
        #content h2, .report-section .card h3 { font-size:1.32em; }
        #content h3, .report-section .card h4 { font-size:1.14em; }
        #content h4 { font-size:1em; }
        #content pre, .report-section pre { overflow-x:auto; overflow-wrap:normal; }
        """
    }
}

/// Keep the original theme preference compatible with the reader's quick menu.
struct ReadingPreferences: DynamicProperty {
    @AppStorage("readingTheme") private var theme = ReadingTheme.automatic
    @AppStorage("readingFont") private var font = ReadingFont.system
    @AppStorage("readingSize") private var size = ReadingStyle().size
    @AppStorage("readingSpacing") private var spacing = ReadingStyle().spacing
    @AppStorage("readingWidth") private var width = ReadingStyle().width

    var value: ReadingStyle {
        get { ReadingStyle(theme: theme, font: font, size: size, spacing: spacing, width: width) }
        nonmutating set {
            theme = newValue.theme
            font = newValue.font
            size = newValue.size
            spacing = newValue.spacing
            width = newValue.width
        }
    }
}
