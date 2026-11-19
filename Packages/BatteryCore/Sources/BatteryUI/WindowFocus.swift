import AppKit
import SwiftUI

/// Menu bar (LSUIElement) apps aren't activated when they open a window, so the
/// window shows up inactive or behind others and the first click only focuses
/// it. This brings the hosting window to the front and makes it key.
public extension View {
    func bringsWindowForward() -> some View {
        background(WindowReader { window in WindowFocus.focus(window) })
    }
}

@MainActor
public enum WindowFocus {
    public static func focus(_ window: NSWindow?) {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    /// SwiftUI's Settings window, once it exists.
    public static func focusSettings() {
        // openSettings creates the window asynchronously.
        for delay in [0.05, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                focus(NSApp.windows.first { $0.identifier?.rawValue.contains("Settings") == true })
            }
        }
    }
}

struct WindowReader: NSViewRepresentable {
    let onWindow: @MainActor (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView { Probe(onWindow: onWindow) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Probe: NSView {
        let onWindow: @MainActor (NSWindow?) -> Void
        init(onWindow: @escaping @MainActor (NSWindow?) -> Void) {
            self.onWindow = onWindow
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let w = window else { return }
            DispatchQueue.main.async { [onWindow] in onWindow(w) }
        }
    }
}
