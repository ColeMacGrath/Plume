import AppKit

/// Native commands that a website cannot intercept as key equivalents.
enum BrowserKeys {
    /// Determines whether the browser handles a key press before the page.
    ///
    /// The letter with Command held counts too. Russian, Greek and Arabic keyboards type their own letters, yet Mac menus
    /// follow the Latin ones that every layout gives for Command.
    ///
    /// - Parameters:
    ///   - event: A key press.
    ///   - loading: Whether the page is loading. Command-period stops it, and otherwise belongs to the page.
    /// - Returns: True for window and primary browser commands.
    static func reserved(_ event: NSEvent, loading: Bool) -> Bool {
        let flags = event.modifierFlags
        guard flags.contains(.command) else { return false }
        let plain = event.charactersIgnoringModifiers
        if reserved(plain, flags) { return loading || plain != "." }
        let menu = event.characters(byApplyingModifiers: flags.intersection([.command, .shift]))
        return reserved(menu, flags) && (loading || menu != ".")
    }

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
        if modifiers == [.command, .option], ["9", "j", back, forward].contains(key) { return true }
        if modifiers == .command { return ["w", "q", "n", "t", "l", ",", "s", "r", ".", "h", "m"].contains(key) }
        if modifiers == [.command, .shift] { return ["t", "n", "w", "s", "\\", "|"].contains(key) }
        return key == "k" && (modifiers == [.command, .option] || modifiers == [.command, .control])
    }

    // The characters AppKit reports for the left and right arrow keys.
    private static let back = "\u{F702}"
    private static let forward = "\u{F703}"
}
