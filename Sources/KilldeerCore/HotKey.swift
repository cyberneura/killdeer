import Foundation

/// A key with modifiers, for the global shortcut that opens the dashboard.
public struct HotKey: Equatable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
        public static let all: Modifiers = [.control, .option, .shift, .command]

        /// In the order macOS writes them.
        public static let ordered: [(modifier: Modifiers, symbol: String, name: String)] = [
            (.control, "⌃", "Control"), (.option, "⌥", "Option"), (.shift, "⇧", "Shift"), (.command, "⌘", "Command"),
        ]
    }

    /// A virtual key code (`kVK_*`): the key's place on the keyboard, not
    /// the character it types.
    public var keyCode: UInt32
    public var modifiers: Modifiers

    public init(keyCode: UInt32, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// ⌘⌥⇧K.
    public static let `default` = HotKey(keyCode: 0x28, modifiers: [.command, .option, .shift])

    public static let defaultsKey = "dashboardHotKey"
    public static let enabledDefaultsKey = "dashboardHotKeyEnabled"

    /// Whether the shortcut can be registered. Shift alone does not count: a
    /// shortcut with no other modifier takes a character away from typing in
    /// every app.
    public var isUsable: Bool {
        !modifiers.isDisjoint(with: [.command, .option, .control]) && KeyNames.name(for: keyCode) != nil
    }

    /// The modifier mask `RegisterEventHotKey` takes (`cmdKey` and the rest
    /// from Carbon's Events.h).
    public var carbonModifiers: UInt32 {
        var mask: UInt32 = 0
        if modifiers.contains(.command) { mask |= 0x0100 }
        if modifiers.contains(.shift) { mask |= 0x0200 }
        if modifiers.contains(.option) { mask |= 0x0800 }
        if modifiers.contains(.control) { mask |= 0x1000 }
        return mask
    }

    /// The modifiers as symbols, in the order macOS writes them.
    public var modifierSymbols: String {
        Modifiers.ordered.filter { modifiers.contains($0.modifier) }.map(\.symbol).joined()
    }

    /// Stored as a dictionary of two integers.
    public var stored: [String: Int] {
        ["keyCode": Int(keyCode), "modifiers": modifiers.rawValue]
    }

    public init?(stored: [String: Any]?) {
        guard let keyCode = stored?["keyCode"] as? Int, let modifiers = stored?["modifiers"] as? Int,
              let code = UInt32(exactly: keyCode)
        else { return nil }
        // Bits this build has no modifier for would be stored but never
        // registered, so they are dropped here.
        self.init(keyCode: code, modifiers: Modifiers(rawValue: modifiers).intersection(.all))
    }
}

/// Names for the keys a shortcut can end in, by virtual key code. The letters
/// and punctuation are named by their place on a US keyboard; the app shows
/// the character the user's own layout puts there when it can.
public enum KeyNames {
    private static let names: [UInt32: String] = {
        var names: [UInt32: String] = [
            0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H", 0x05: "G", 0x06: "Z", 0x07: "X",
            0x08: "C", 0x09: "V", 0x0B: "B", 0x0C: "Q", 0x0D: "W", 0x0E: "E", 0x0F: "R", 0x10: "Y",
            0x11: "T", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x16: "6", 0x17: "5", 0x18: "=",
            0x19: "9", 0x1A: "7", 0x1B: "-", 0x1C: "8", 0x1D: "0", 0x1E: "]", 0x1F: "O", 0x20: "U",
            0x21: "[", 0x22: "I", 0x23: "P", 0x25: "L", 0x26: "J", 0x27: "'", 0x28: "K", 0x29: ";",
            0x2A: "\\", 0x2B: ",", 0x2C: "/", 0x2D: "N", 0x2E: "M", 0x2F: ".", 0x32: "`",
            0x24: "Return", 0x30: "Tab", 0x31: "Space", 0x33: "Delete", 0x75: "Forward Delete",
            0x73: "Home", 0x77: "End", 0x74: "Page Up", 0x79: "Page Down",
            0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
            0x5D: "¥", 0x5E: "_",
        ]
        let functionKeys: [UInt32] = [
            0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D,
            0x67, 0x6F, 0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A,
        ]
        for (index, code) in functionKeys.enumerated() { names[code] = "F\(index + 1)" }
        return names
    }()

    /// nil for a key a shortcut cannot end in: Escape, which cancels choosing
    /// a key, and the modifiers and keypad keys.
    public static func name(for keyCode: UInt32) -> String? {
        names[keyCode]
    }

    /// Whether the key types a character, so that the keyboard layout names it.
    public static func isCharacterKey(_ keyCode: UInt32) -> Bool {
        guard let name = names[keyCode] else { return false }
        return name.count == 1 && !"←→↓↑".contains(name)
    }
}
