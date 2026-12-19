import SwiftUI

/// App-wide keyboard preferences, independent of sites and spaces.
@Observable final class SettingsModel {
    /// A stable destination in the standard Mac Settings toolbar.
    enum Pane: String, CaseIterable {
        /// Browser, search and archive preferences.
        case general
        /// Ordinary profiles and their colors.
        case spaces
        /// Provider access for one ordinary space.
        case extensions
        /// How to open links received from other apps.
        case links
        /// Local site grants and HTTP exceptions.
        case privacy
        /// Customizable menu bindings.
        case shortcuts
    }

    /// The last pane, shared with direct menu actions.
    ///
    /// Never stores the selected space or site.
    var pane: Pane {
        didSet {
            if oldValue != pane { defaults?.set(pane.rawValue, forKey: "settingsPane") }
        }
    }

    private let defaults: UserDefaults?
    private let key = "alternateMenuKeys"
    private var alternatives: Set<Shortcut>

    /// Creates preferences, keeping Debug and previews entirely in memory.
    ///
    /// - Parameter defaults: Optional preference storage for the installed browser.
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        pane = defaults?.string(forKey: "settingsPane").flatMap(Pane.init(rawValue:)) ?? .general
        alternatives = Set((defaults?.stringArray(forKey: key) ?? []).compactMap(Shortcut.init(rawValue:)))
    }

    /// Whether any command differs from its standard assignment.
    var customized: Bool { !alternatives.isEmpty }

    /// Whether the given command uses its alternative key equivalent.
    subscript(command: Shortcut) -> Bool {
        get { alternatives.contains(command) }
        set {
            if newValue { alternatives.insert(command) } else { alternatives.remove(command) }
            defaults?.set(alternatives.map(\.rawValue).sorted(), forKey: key)
        }
    }

    /// Returns the key equivalent currently shown in the menu.
    ///
    /// - Parameter command: The operation receiving keyboard input.
    /// - Returns: One of two reserved bindings for that operation.
    func keys(_ command: Shortcut) -> KeyboardShortcut { command.binding(self[command]).keys }

    /// Restores all keyboard shortcuts without changing other settings.
    func reset() {
        alternatives.removeAll()
        defaults?.removeObject(forKey: key)
    }
}
