import AppKit
import Carbon.HIToolbox
import Combine
import KilldeerCore

/// Which charts the dashboard shows, kept in the user defaults.
@MainActor
final class DashboardSettings: ObservableObject {
    @Published var hiddenGraphs: Set<DashboardGraph> {
        didSet {
            defaults.set(hiddenGraphs.map(\.rawValue).sorted(), forKey: DashboardGraph.hiddenDefaultsKey)
        }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hiddenGraphs = DashboardGraph.parseHidden(defaults.stringArray(forKey: DashboardGraph.hiddenDefaultsKey))
    }

    var visibleGraphs: [DashboardGraph] {
        DashboardGraph.allCases.filter { !hiddenGraphs.contains($0) }
    }

    func isShown(_ graph: DashboardGraph) -> Bool { !hiddenGraphs.contains(graph) }

    func setShown(_ graph: DashboardGraph, _ shown: Bool) {
        if shown {
            hiddenGraphs.remove(graph)
        } else {
            hiddenGraphs.insert(graph)
        }
    }
}

/// The global shortcut that opens the dashboard: the stored choice, and its
/// registration with the system.
///
/// Carbon's `RegisterEventHotKey` rather than an event monitor: a global
/// monitor needs the Accessibility permission and only watches, so the key
/// would also reach the app in front.
@MainActor
final class DashboardHotKey: ObservableObject {
    /// The shortcut in use and kept in the user defaults. Only a combination
    /// that could be registered gets here, so that a half-finished edit, or
    /// one another app holds, leaves the last working shortcut in place.
    @Published private(set) var hotKey: HotKey

    /// What the settings window shows: `hotKey`, or a combination being
    /// edited that cannot be used yet.
    @Published private(set) var draft: HotKey

    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: HotKey.enabledDefaultsKey)
            if !isEnabled { endCapture() }
            draft = hotKey
            register()
        }
    }

    /// Why the shortcut is not working, for the settings window.
    @Published private(set) var problem: String?

    /// Whether the settings window is waiting for the key the shortcut ends
    /// in. The shortcut is let go meanwhile, or pressing the current one to
    /// keep it would open the dashboard instead.
    @Published private(set) var isCapturing = false {
        didSet { register() }
    }
    private var captureMonitor: Any?
    private var captureEndObserver: NSObjectProtocol?

    private let defaults: UserDefaults
    private let action: () -> Void
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    init(defaults: UserDefaults = .standard, action: @escaping () -> Void) {
        self.defaults = defaults
        self.action = action
        let saved = defaults.dictionary(forKey: HotKey.defaultsKey)
        let stored = HotKey(stored: saved).flatMap { $0.isUsable ? $0 : nil }
        hotKey = stored ?? .default
        draft = stored ?? .default
        isEnabled = defaults.object(forKey: HotKey.enabledDefaultsKey) as? Bool ?? true
        installHandler()
        register()
        // The saved value is left as it is: it may come from a launch
        // argument, and clearing it would clear the saved shortcut under it.
        if saved != nil, stored == nil, problem == nil {
            problem = "The saved shortcut cannot be used." + inUse
        }
    }

    private func installHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<DashboardHotKey>.fromOpaque(userData).takeUnretainedValue()
            // Carbon delivers application events on the main thread.
            MainActor.assumeIsolated { owner.action() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        if status != noErr { problem = "The shortcut could not be set up (error \(status))." }
    }

    /// Puts `key` in use if it can be registered; otherwise the shortcut in
    /// use stays, and `problem` says why.
    func propose(_ key: HotKey) {
        // A modifier pressed while waiting for a key ends the wait, so that
        // the combination is tried now rather than saved untried.
        endCapture()
        draft = key
        guard key.isUsable else {
            problem = "Choose a key and at least one of Control, Option or Command." + inUse
            return
        }
        let previous = hotKey
        hotKey = key
        guard register() else {
            let failure = problem ?? ""
            hotKey = previous
            register()
            problem = failure + inUse
            return
        }
        defaults.set(key.stored, forKey: HotKey.defaultsKey)
    }

    /// What is registered now, for the end of a problem.
    private var inUse: String {
        guard isEnabled else { return "" }
        return hotKeyRef != nil
            ? " \(Self.describe(hotKey)) stays in use."
            : " \(Self.describe(hotKey)) is not registered either."
    }

    static func describe(_ key: HotKey) -> String {
        key.modifierSymbols + keyName(key.keyCode)
    }

    /// False when the shortcut should be registered and could not be.
    @discardableResult
    private func register() -> Bool {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        guard handlerRef != nil else { return false }
        problem = nil
        guard isEnabled, !isCapturing else { return true }
        // "KDHK": one shortcut, so the identifier is only there to be non-zero.
        let identifier = EventHotKeyID(signature: OSType(0x4B44_484B), id: 1)
        // Exclusive, because a plain registration succeeds even when another
        // app holds the combination exclusively, and then never fires; an
        // exclusive one fails instead. Another app's plain registration is
        // not reported either way, and both apps then get the key.
        let status = RegisterEventHotKey(hotKey.keyCode, hotKey.carbonModifiers, identifier,
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &hotKeyRef)
        guard status == noErr else {
            hotKeyRef = nil
            problem = status == eventHotKeyExistsErr
                ? "Another app already uses this shortcut."
                : "The shortcut could not be registered (error \(status))."
            return false
        }
        return true
    }

    /// Takes the next key pressed in the app as the shortcut's key. Held here
    /// rather than in the view: closing the settings window keeps its view
    /// alive without telling it, and a monitor left behind would take a key
    /// typed anywhere in the app and keep the shortcut let go.
    func beginCapture() {
        guard captureMonitor == nil else { return }
        isCapturing = true
        captureMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let keyCode = UInt32(event.keyCode)
            let flags = event.modifierFlags
            MainActor.assumeIsolated { self.capture(keyCode: keyCode, flags: flags) }
            // Every key goes to the capture, none to the window underneath.
            return nil
        }
        // The key window changes when the settings window closes, when
        // another window of the app comes forward and when the app is left;
        // the key typed next would then be meant for something else.
        captureEndObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.endCapture() }
        }
    }

    func endCapture() {
        if let captureMonitor { NSEvent.removeMonitor(captureMonitor) }
        if let captureEndObserver { NotificationCenter.default.removeObserver(captureEndObserver) }
        captureMonitor = nil
        captureEndObserver = nil
        // An edit the capture was finishing is dropped with it; `capture`
        // has taken what it needs from the draft before ending.
        draft = hotKey
        if isCapturing { isCapturing = false }
    }

    private func capture(keyCode: UInt32, flags: NSEvent.ModifierFlags) {
        // Escape cancels.
        if keyCode == 0x35 {
            endCapture()
            return
        }
        guard KeyNames.name(for: keyCode) != nil else { return }
        var key = draft
        key.keyCode = keyCode
        // Modifiers held with the key replace the buttons', so that a
        // shortcut nothing else has taken can be entered in one go.
        let held = Self.modifiers(flags)
        if !held.isEmpty { key.modifiers = held }
        endCapture()
        propose(key)
    }

    private static func modifiers(_ flags: NSEvent.ModifierFlags) -> HotKey.Modifiers {
        var modifiers: HotKey.Modifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        return modifiers
    }

    /// The key's name as the user's keyboard layout prints it, falling back
    /// to its place on a US keyboard.
    static func keyName(_ keyCode: UInt32) -> String {
        if KeyNames.isCharacterKey(keyCode), let typed = layoutCharacter(keyCode) {
            return typed.uppercased()
        }
        return KeyNames.name(for: keyCode) ?? "Key \(keyCode)"
    }

    private static func layoutCharacter(_ keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var characters = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return OSStatus(paramErr)
            }
            return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, characters.count,
                                  &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
