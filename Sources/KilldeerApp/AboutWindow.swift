import AppKit
import KilldeerCore
import SwiftUI

@MainActor
enum AboutWindow {
    private static var window: NSWindow?

    static func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private static func makeWindow() -> NSWindow {
        let bundle = Bundle.main
        let content = NSHostingView(rootView: AboutView(
            icon: NSApp.applicationIconImage,
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            buildTime: (bundle.object(forInfoDictionaryKey: "KilldeerBuildEpoch") as? Int)
                .flatMap(BuildDate.localText(epochSeconds:))
        ))
        let size = content.fittingSize
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "About Killdeer"
        window.isReleasedWhenClosed = false
        window.contentView = content
        window.center()
        return window
    }
}

private struct AboutView: View {
    let icon: NSImage?
    let version: String?
    let buildTime: String?

    var body: some View {
        VStack(spacing: 14) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 72, height: 72)
                    .accessibilityHidden(true)
            }
            Text("Killdeer")
                .font(.title.bold())
            VStack(spacing: 4) {
                Text(version.map { "Version \($0)" } ?? "Development Build")
                if let buildTime {
                    Text(buildTime).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .textSelection(.enabled)
        }
        .padding(.vertical, 28)
        .frame(width: 320)
    }
}
