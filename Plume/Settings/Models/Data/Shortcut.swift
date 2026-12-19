import SwiftUI

/// Customizable commands with two disjoint key equivalents each.
enum Shortcut: String, CaseIterable {
    /// Opens the visit list.
    case history
    /// Opens saved destinations.
    case bookmarks
    /// Selects rows from the keyboard.
    case focus
    /// Shows or hides the fixed sidebar in the active window.
    case sidebar
    /// Moves the selected tab across the pin divider.
    case pin
    /// Closes the selected tab.
    case close

    /// The menu action described in Settings.
    var label: LocalizedStringKey {
        switch self {
        case .history: "History"
        case .bookmarks: "Bookmarks"
        case .focus: "Focus tabs"
        case .sidebar: "Show or hide sidebar"
        case .pin: "Pin tab"
        case .close: "Close tab"
        }
    }

    /// The native key equivalent and its visual label in Settings.
    ///
    /// - Parameter alternate: Whether to use the second binding.
    /// - Returns: A fixed pairing that cannot override the system's editing or window keys.
    func binding(_ alternate: Bool) -> (keys: KeyboardShortcut, title: String) {
        switch (self, alternate) {
        case (.history, false): (.init("h", modifiers: [.command, .shift]), "⇧⌘H")
        case (.bookmarks, false): (.init("b", modifiers: [.command, .shift]), "⇧⌘B")
        case (.focus, false): (.init("9", modifiers: [.command, .control]), "⌃⌘9")
        case (.sidebar, false): (.init("s"), "⌘S")
        case (.pin, false): (.init("p", modifiers: [.command, .option]), "⌥⌘P")
        case (.close, false): (.init("k", modifiers: [.command, .option]), "⌥⌘K")
        case (.history, true): (.init("y", modifiers: [.command, .control]), "⌃⌘Y")
        case (.bookmarks, true): (.init("b", modifiers: [.command, .option]), "⌥⌘B")
        case (.focus, true): (.init("9", modifiers: [.command, .option]), "⌥⌘9")
        case (.sidebar, true): (.init("s", modifiers: [.command, .control]), "⌃⌘S")
        case (.pin, true): (.init("p", modifiers: [.command, .control]), "⌃⌘P")
        case (.close, true): (.init("k", modifiers: [.command, .control]), "⌃⌘K")
        }
    }
}
