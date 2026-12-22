import AppKit
import Sparkle

/// Check for Updates… in the status item's menu, through Sparkle. There is no
/// automatic check: `SUEnableAutomaticChecks` is false in packaging/Info.plist,
/// which also keeps Sparkle from asking on the second launch whether it may
/// check by itself.
@MainActor
final class Updater {
    private let controller: SPUStandardUpdaterController?

    init() {
        // A debug run (`swift run killdeer-app`) is a bare executable with no
        // feed or public key, and Sparkle would greet it with an error alert.
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            controller = nil
            return
        }
        controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
        )
    }

    var isAvailable: Bool { controller != nil }

    /// False while a check or an update is already under way.
    var canCheckForUpdates: Bool { controller?.updater.canCheckForUpdates ?? false }

    func checkForUpdates() {
        // An LSUIElement app is not frontmost after a status item click, and
        // Sparkle's window would open behind the app the user was in.
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }
}
