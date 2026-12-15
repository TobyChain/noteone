import SwiftUI

struct ReadingPreferencesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var preferences = ReadingPreferences()
    @State private var draft = ReadingStyle()

    private var sample: String {
        L("""
        ## 午后的书店

        雨停了，斜照进来的阳光落在书架上。翻开一本旧书，两页之间夹着一张车票，日期是十年前的今天。

        > 读到喜欢的句子时，可以停下来，留一行自己的想法。

        **阅读笔记**  纸页的边缘微微卷起，铅笔留下的字迹依然清晰。
        """, """
        ## An afternoon at the bookshop

        After the rain, sunlight fell across the shelves. Between two pages of an old book I found a train ticket dated ten years ago today.

        > When a sentence stays with you, pause and leave a thought of your own.

        **Reading notes**  The edges of the paper had curled, but the pencil marks were still clear.
        """)
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(L("外观与阅读", "Appearance & Reading")).font(.title2.bold())
                Spacer()
                Button(L("恢复默认", "Restore Defaults")) { draft = ReadingStyle() }
                    .buttonStyle(.link)
            }
            HStack(spacing: 8) {
                ForEach(ReadingTheme.allCases, id: \.self) { theme in
                    swatch(theme)
                }
            }
            NewLoreWebView(htmlContent: sample, format: .markdown, preview: draft)
                .frame(maxWidth: .infinity, minHeight: 190)
                .clipShape(RoundedRectangle(cornerRadius: DG.r8))
                .overlay(RoundedRectangle(cornerRadius: DG.r8).stroke(Color.hairline))
            Grid(horizontalSpacing: 24, verticalSpacing: 12) {
                GridRow {
                    HStack {
                        Text(L("字体", "Font"))
                        Picker(L("字体", "Font"), selection: $draft.font) {
                            ForEach(ReadingFont.allCases, id: \.self) { font in
                                Text(font.name).tag(font)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        Spacer(minLength: 0)
                    }
                    slider(L("字号", "Size"), $draft.size, 13...24, step: 1, text: "\(Int(draft.size)) px")
                }
                GridRow {
                    slider(L("行距", "Spacing"), $draft.spacing, 1.3...2.2, step: 0.1,
                           text: String(format: "%.1f×", draft.spacing))
                    slider(L("栏宽", "Width"), $draft.width, 520...1000, step: 20, text: "\(Int(draft.width)) px")
                }
            }
            .disabled(draft.theme == .original)
            Divider()
            HStack {
                Text(draft.theme == .original
                     ? L("沿用原稿配色和排版。", "Use the original colors and typography.")
                     : L("预览按比例展示栏宽。应用后用于新知日报和 Markdown。", "Column width is scaled here. Applies to daily reports and Markdown."))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("应用", "Apply")) {
                    preferences.value = draft
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 760, height: 524)
        .onAppear { draft = preferences.value }
    }

    /// Use the palette's actual ink and canvas, plus an explicit selection border.
    private func swatch(_ theme: ReadingTheme) -> some View {
        let palette = theme.resolved(in: scheme).palette
        let selected = draft.theme == theme
        return Button { draft.theme = theme } label: {
            VStack(spacing: 6) {
                Group {
                    if theme == .automatic { Image(systemName: "circle.lefthalf.filled") }
                    else if theme == .original { Image(systemName: "doc.plaintext") }
                    else { Text("Aa").font(.system(size: 19, weight: .medium, design: .serif)) }
                }
                .foregroundStyle(palette.map { color($0.ink) } ?? Color.ink)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(palette.map { color($0.canvas) } ?? Color.canvasSecondary, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? Color.accent : Color.hairline, lineWidth: selected ? 2 : 1))
                Text(theme.label).font(.caption).lineLimit(1).minimumScaleFactor(0.85)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Match WebKit's sRGB hex values for the native swatches.
    private func color(_ hex: String) -> Color {
        let rgb = Int(hex.dropFirst(), radix: 16) ?? 0
        return Color(.sRGB, red: Double(rgb >> 16) / 255,
                     green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    /// Show numeric values at a stable width while dragging.
    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double, text: String) -> some View {
        HStack {
            Text(title)
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(title).accessibilityValue(text)
            Text(text).monospacedDigit().frame(width: 62, alignment: .trailing)
        }
    }
}
