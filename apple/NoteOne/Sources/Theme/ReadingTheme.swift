import SwiftUI

enum ReadingTheme: String, CaseIterable {
    case automatic, dark, ink, forest, ocean, light, paper, parchment, original

    var label: String {
        switch self {
        case .automatic: L("跟随应用", "Match App")
        case .dark: L("深色", "Dark")
        case .light: L("明亮白", "White")
        case .paper: L("暖白纸", "Warm Paper")
        case .ink: L("墨水黑", "Ink")
        case .forest: L("森林夜", "Forest")
        case .ocean: L("深海蓝", "Ocean")
        case .parchment: L("暖灰纸", "Parchment")
        case .original: L("保留原稿", "Original")
        }
    }

    /// The window's effective appearance includes both app overrides and system changes.
    func resolved(in scheme: ColorScheme) -> Self {
        self == .automatic ? (scheme == .dark ? .dark : .light) : self
    }

    struct Palette {
        let canvas, surface, border, ink, secondary, link, accent: String
        let isDark: Bool
    }

    /// The same values drive both the chooser and the two document formats.
    var palette: Palette? {
        let canvas, surface, border, ink, secondary, link, accent: String
        switch self {
        case .dark:
            (canvas, surface, border) = ("#1c1c1e", "#28282a", "#38383a")
            (ink, secondary, link, accent) = ("#f5f5f7", "#9e9ea3", "#588eff", "#588eff")
        case .light:
            (canvas, surface, border) = ("#ffffff", "#f7f7f5", "#e8e7e4")
            (ink, secondary, link, accent) = ("#191919", "#6b6b6b", "#1a6dc2", "#6c47ff")
        case .paper:
            (canvas, surface, border) = ("#fbfaf6", "#f3efe5", "#e6dfcd")
            (ink, secondary, link, accent) = ("#1a1c2c", "#3b3f5c", "#7c5cff", "#d96f3a")
        case .ink:
            (canvas, surface, border) = ("#121212", "#1d1d1d", "#323232")
            (ink, secondary, link, accent) = ("#d4d4d4", "#a0a0a0", "#a8b4be", "#a8b4be")
        case .forest:
            (canvas, surface, border) = ("#202824", "#2a342e", "#405047")
            (ink, secondary, link, accent) = ("#d3ddd5", "#a1b4a6", "#8fae99", "#8fae99")
        case .ocean:
            (canvas, surface, border) = ("#202631", "#2a3240", "#404b5d")
            (ink, secondary, link, accent) = ("#d8dee9", "#a0aec0", "#88a9bf", "#88a9bf")
        case .parchment:
            (canvas, surface, border) = ("#edeae3", "#e3ded4", "#d1cabb")
            (ink, secondary, link, accent) = ("#37352f", "#676052", "#765638", "#856b50")
        case .automatic, .original:
            return nil
        }
        return Palette(canvas: canvas, surface: surface, border: border, ink: ink, secondary: secondary,
                       link: link, accent: accent, isDark: [.dark, .ink, .forest, .ocean].contains(self))
    }
}

extension ReadingTheme.Palette {
    var stylesheet: String {
        """
        :root {
          color-scheme: \(isDark ? "dark" : "light");
          --canvas:\(canvas); --paper:var(--canvas); --surface:\(surface); --paper-2:var(--surface);
          --hairline:\(border); --line:var(--hairline); --hairline-soft:var(--hairline);
          --hairline-strong:\(secondary); --surface-soft:var(--hairline);
          --ink:\(ink); --ink-deep:var(--ink); --charcoal:var(--ink); --ink-2:var(--ink);
          --slate:\(secondary); --ink-3:var(--slate); --steel:var(--slate); --stone:var(--slate); --muted:var(--slate);
          --link-blue:\(link); --accent-2:var(--link-blue); --primary:\(accent); --accent:var(--primary);
          --primary-pressed:var(--primary); --brand-purple-800:var(--ink);
          --tint-lavender:color-mix(in srgb,var(--primary) 10%,var(--canvas));
          --shadow-subtle:none; --shadow-card:none;
        }
        html,body { background-color:var(--canvas); color:var(--ink); }
        body > nav[style] { background:var(--surface) !important; }
        body > nav[style] a, a:hover { color:var(--link-blue) !important; }
        .toc-entry.active .toc-entry-num { color:\(isDark ? "var(--canvas)" : "#fff"); }
        pre, blockquote { background:var(--surface); border-color:var(--line); }
        blockquote { border-left-color:var(--accent); }
        """
    }
}

struct ReadingThemePicker: View {
    @AppStorage("readingTheme") private var selection = ReadingTheme.automatic

    var body: some View {
        Picker(L("阅读主题", "Reading Theme"), selection: $selection) {
            ForEach(ReadingTheme.allCases, id: \.self) { theme in
                Text(theme.label).tag(theme)
            }
        }
    }
}

struct ReadingThemeMenu: View {
    @State private var showPreferences = false

    var body: some View {
        Menu {
            ReadingThemePicker().pickerStyle(.inline)
            Divider()
            Button(L("排版与预览…", "Typography & Preview…")) { showPreferences = true }
        } label: {
            Label(L("阅读主题", "Reading Theme"), systemImage: "textformat.size")
                .labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("切换阅读主题", "Change reading theme"))
        .sheet(isPresented: $showPreferences) { ReadingPreferencesView() }
    }
}
