import AppKit
import SwiftUI

/// The dashboard in a window of its own, for the global shortcut.
///
/// A window rather than the status item's popover: a menu bar manager can
/// move the item off screen, and a popover pinned to it would open there too.
@MainActor
final class DashboardWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let makeContent: () -> AnyView
    private let visibilityChanged: (Bool) -> Void

    init(makeContent: @escaping () -> AnyView, visibilityChanged: @escaping (Bool) -> Void) {
        self.makeContent = makeContent
        self.visibilityChanged = visibilityChanged
    }

    /// Opens the window, or closes it when it is already in front.
    func toggle() {
        if let window, window.isVisible, window.isKeyWindow, NSApp.isActive {
            window.performClose(nil)
        } else {
            show()
        }
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        if !window.isVisible {
            // Built afresh on each opening and dropped on closing, so that a
            // hidden window does not redraw the charts at every poll.
            window.contentView = NSHostingView(rootView: makeContent())
            place(window)
            visibilityChanged(true)
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 840),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Killdeer"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 640, height: 420)
        window.appearance = NSAppearance(named: .darkAqua)
        window.delegate = self
        return window
    }

    /// On the screen the pointer is on, which is where the user is looking
    /// when they press the shortcut.
    private func place(_ window: NSWindow) {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            window.center()
            return
        }
        let size = NSSize(width: min(1400, visible.width - 32),
                          height: min(DashboardView.defaultHeight, visible.height - 48))
        window.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                               width: size.width, height: size.height), display: false)
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        visibilityChanged(false)
    }
}
