import AppKit
import Carbon.HIToolbox

/// ⌘Q asks before quitting. A local monitor sees key events inside
/// `-[NSApplication sendEvent:]`, before key equivalents reach the menu, so
/// returning nil keeps ⌘Q from ever reaching a Quit item.
///
/// The app menu's Quit has no key equivalent on purpose: a ⌘Q the monitor does
/// not see (a menu being tracked) then does nothing instead of quitting
/// unasked. Quit chosen with the mouse, from the status item's menu, quits at
/// once, and so do the Dock, logging out and shutting down, which go through
/// `terminate:`.
@MainActor
enum QuitConfirmation {
    private static var monitor: Any?
    private static var alert: NSAlert?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard isCommandQ(event) else { return event }
            // AppKit calls local monitors on the main thread.
            MainActor.assumeIsolated {
                // Holding ⌘Q must not answer the question it has just asked.
                if !event.isARepeat { commandQ() }
            }
            return nil
        }
    }

    /// Reads the character ⌘ produces, as the menu does: without modifiers,
    /// "Dvorak - QWERTY ⌘" gives `'` on the Q key and `q` on the X key.
    /// Layouts whose ⌘ layer is not ASCII are matched by key position.
    nonisolated static func isCommandQ(_ event: NSEvent) -> Bool {
        // Shift-⌘Q is the system's Log Out and Option-⌘Q is Quit and Keep Windows.
        let held = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard held == .command else { return false }
        if let characters = event.characters, !characters.isEmpty, characters.allSatisfy(\.isASCII) {
            return characters.lowercased() == "q"
        }
        return event.keyCode == UInt16(kVK_ANSI_Q)
    }

    private static func commandQ() {
        if let alert {
            // The sheet stays on its window when the user moves to another
            // one; a ⌘Q there brings the question back instead of answering
            // one that is out of sight.
            if alert.window.isKeyWindow {
                finish(alert, with: .alertFirstButtonReturn)
            } else {
                (alert.window.sheetParent ?? alert.window).makeKeyAndOrderFront(nil)
            }
            return
        }
        // A sheet or modal window that is already up would hide this question
        // behind it, and a second ⌘Q would then quit without it being seen.
        // While a sheet is up it is the key window itself, hence sheetParent.
        if let key = NSApp.keyWindow, key.sheetParent != nil || key.attachedSheet != nil { return }
        if NSApp.modalWindow != nil { return }
        ask()
    }

    private static func ask() {
        let alert = NSAlert()
        alert.messageText = "Quit Killdeer?"
        alert.informativeText = "Press ⌘Q again to quit."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        self.alert = alert

        // The popover's window is untitled and would make a sheet that hangs
        // off the status item, so only an ordinary window gets one.
        if let window = NSApp.keyWindow, window.styleMask.contains(.titled), window.isVisible {
            alert.beginSheetModal(for: window) { response in
                MainActor.assumeIsolated { answered(response) }
            }
        } else {
            NSApp.activate()
            answered(alert.runModal())
        }
    }

    private static func finish(_ alert: NSAlert, with response: NSApplication.ModalResponse) {
        if let sheetParent = alert.window.sheetParent {
            sheetParent.endSheet(alert.window, returnCode: response)
        } else {
            NSApp.stopModal(withCode: response)
        }
    }

    private static func answered(_ response: NSApplication.ModalResponse) {
        alert = nil
        if response == .alertFirstButtonReturn {
            NSApp.terminate(nil)
        }
    }
}
