import SwiftUI

struct ContentView: View {
    @EnvironmentObject var localSession: LocalSessionService

    var body: some View {
        MainSplitView()
            .environmentObject(localSession)
            .background(MainWindowSize())
    }
}

/// New windows use the current screen. Existing users keep their own window sizes.
struct MainWindowSize: NSViewRepresentable {
    static func preferred(on screen: NSScreen?) -> CGSize {
        guard let size = screen?.visibleFrame.size else { return CGSize(width: 1240, height: 800) }
        return CGSize(width: min(1440, (size.width * 0.84).rounded()),
                      height: min(920, (size.height * 0.84).rounded()))
    }

    func makeNSView(context: Context) -> NSView { WindowProbe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class WindowProbe: NSView {
        /// SwiftUI restores the last frame before consulting defaultSize. Migrate the old default once.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak window] in
                let key = "didMigrateMainWindowSize"
                guard let window, !UserDefaults.standard.bool(forKey: key) else { return }
                UserDefaults.standard.set(true, forKey: key)
                guard !window.styleMask.contains(.fullScreen), let screen = window.screen else { return }
                let old = CGSize(width: 900, height: 600)
                guard window.frame.size == old || window.contentView?.bounds.size == old else { return }
                let size = MainWindowSize.preferred(on: screen)
                guard size.width > old.width, size.height > old.height else { return }
                let area = screen.visibleFrame
                let frame = NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                                   width: size.width, height: size.height)
                window.setFrame(frame.integral, display: true)
            }
        }
    }
}
