import AppKit

/// Native commands that a website cannot intercept as key equivalents.
enum BrowserKeys {
    /// Determines whether AppKit's main menu gets exclusive handling.
    ///
    /// - Parameters:
    ///   - characters: The event characters ignoring modifiers.
    ///   - flags: The modifiers pressed with the key.
    /// - Returns: True for window and primary browser commands.
    static func reserved(_ characters: String?, _ flags: NSEvent.ModifierFlags) -> Bool {
        guard flags.contains(.command), let key = characters?.lowercased() else { return false }
        let modifiers = flags.intersection([.command, .option, .shift, .control])
        if modifiers == .command, key.utf8.count == 1, ("1"..."9").contains(key) { return true }
        if modifiers == [.command, .control] && ["1", "2", "9", "s", "h"].contains(key) { return true }
        if modifiers == [.command, .option], key == "9" { return true }
        if modifiers == .command { return ["w", "q", "n", "t", "l", ",", "s"].contains(key) }
        if modifiers == [.command, .shift] { return ["t", "n", "w", "s", "\\", "|"].contains(key) }
        return key == "k" && (modifiers == [.command, .option] || modifiers == [.command, .control])
    }
}
