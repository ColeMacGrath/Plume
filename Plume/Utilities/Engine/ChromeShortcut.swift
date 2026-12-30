import AppKit

/// Keys that run a command of a Chrome extension.
struct ChromeShortcut: Hashable {
    /// The unmodified key in lowercase, or one of `named`.
    let key: String
    let modifiers: NSEvent.ModifierFlags

    private static let order: [(name: String, flag: NSEvent.ModifierFlags, symbol: String)] = [
        ("MacCtrl", .control, "⌃"), ("Alt", .option, "⌥"), ("Shift", .shift, "⇧"), ("Command", .command, "⌘"),
    ]
    /// Chrome’s names for keys without a letter, with the character macOS reports and the symbol to show.
    private static let named: [(name: String, key: String, symbol: String)] = [
        ("Comma", ",", ","), ("Period", ".", "."), ("Space", " ", "Space"),
        ("Up", "\u{F700}", "↑"), ("Down", "\u{F701}", "↓"), ("Left", "\u{F702}", "←"), ("Right", "\u{F703}", "→"),
        ("Home", "\u{F729}", "↖"), ("End", "\u{F72B}", "↘"), ("PageUp", "\u{F72C}", "⇞"), ("PageDown", "\u{F72D}", "⇟"),
    ]
    private static let used: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(modifiers.rawValue)
    }

    /// Reads keys in the form a manifest uses, such as `Ctrl+Shift+Y`.
    ///
    /// As in Chrome on a Mac, `Ctrl` means Command and `MacCtrl` means Control.
    ///
    /// The result is nil unless there is one known key with Command, Control or Option.
    ///
    /// - Parameter text: The manifest’s or Plume’s saved text.
    init?(_ text: String) {
        var modifiers: NSEvent.ModifierFlags = []
        var key: String?
        for part in text.split(separator: "+").map(String.init) {
            switch part {
            case "Ctrl", "Command": modifiers.insert(.command)
            case "MacCtrl": modifiers.insert(.control)
            case "Alt", "Option": modifiers.insert(.option)
            case "Shift": modifiers.insert(.shift)
            default:
                guard key == nil else { return nil }
                if let match = Self.named.first(where: { $0.name == part }) {
                    key = match.key
                } else if part.wholeMatch(of: /[A-Z0-9]/) != nil {
                    key = part.lowercased()
                } else {
                    return nil
                }
            }
        }
        guard let key, !modifiers.isDisjoint(with: [.command, .control, .option]) else { return nil }
        self.key = key
        self.modifiers = modifiers
    }

    /// Reads the keys of an event.
    ///
    /// The result is nil for keys that Chrome doesn’t accept as a shortcut.
    ///
    /// - Parameter event: A key press.
    init?(_ event: NSEvent) {
        // The physical key without Option’s special characters, in the person’s own layout.
        guard event.type == .keyDown, let typed = event.characters(byApplyingModifiers: [])?.lowercased() else {
            return nil
        }
        let modifiers = event.modifierFlags.intersection(Self.used)
        let known = Self.named.contains { $0.key == typed } || typed.wholeMatch(of: /[a-z0-9]/) != nil
        guard known, !modifiers.isDisjoint(with: [.command, .control, .option]) else { return nil }
        key = typed
        self.modifiers = modifiers
    }

    private var name: (name: String, key: String, symbol: String) {
        Self.named.first { $0.key == key } ?? (key.uppercased(), key, key.uppercased())
    }

    /// The form that ``init(_:)-(String)`` reads.
    var text: String {
        (Self.order.filter { modifiers.contains($0.flag) }.map(\.name) + [name.name]).joined(separator: "+")
    }

    /// The form that Mac menus show, which Chrome also reports to extensions.
    var title: String { Self.order.filter { modifiers.contains($0.flag) }.map(\.symbol).joined() + name.symbol }

    /// Whether Plume, its menus or text editing already use these keys.
    ///
    /// An extension never takes over a command of the browser, not even when a menu changes later.
    ///
    /// - Parameter menu: The app’s menu bar.
    /// - Returns: True when the extension must not have them.
    func isTaken(in menu: NSMenu?) -> Bool {
        if BrowserKeys.reserved(key, modifiers) { return true }
        // Copying, undoing, quitting and switching tabs stay with the person whatever the menus say.
        if modifiers == .command, "acvxzqwhmtnrlf,".contains(key) || Int(key) != nil { return true }
        if modifiers == [.command, .shift], "ztnv".contains(key) { return true }
        return Self.contains(self, in: menu, depth: 0)
    }

    private static func contains(_ shortcut: ChromeShortcut, in menu: NSMenu?, depth: Int) -> Bool {
        guard let menu, depth < 6 else { return false }
        return menu.items.contains { item in
            if contains(shortcut, in: item.submenu, depth: depth + 1) { return true }
            guard !item.keyEquivalent.isEmpty else { return false }
            var modifiers = item.keyEquivalentModifierMask.intersection(used)
            // An uppercase equivalent means Shift.
            if item.keyEquivalent != item.keyEquivalent.lowercased() { modifiers.insert(.shift) }
            return item.keyEquivalent.lowercased() == shortcut.key && modifiers == shortcut.modifiers
        }
    }
}
