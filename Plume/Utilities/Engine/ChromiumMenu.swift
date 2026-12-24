import AppKit

/// What the person right-clicked in a Chromium page, as the engine reported it.
struct ChromiumMenu {
    /// Where the click was, in view points.
    let point: CGPoint
    /// The link under the pointer, if it is a web address.
    let link: WebAddress?
    /// The selected text, if any.
    let selection: String
    /// Image and originating main document for native save actions.
    var image: WebAddress?
    var document: URL?
    /// Whether the engine holds a picture from under the pointer that it can copy.
    var copiesPicture = false
    /// Whether the click was in an editable field.
    let editable: Bool
    /// The misspelled word under the pointer in an editable field.
    var misspelled: String?
    /// Chromium's corrections for it, best first.
    var guesses: [String] = []
}

/// A closure-backed menu item for the Chromium page's context menu.
final class ChromiumMenuAction: NSObject {
    /// The menu item that retains this action while installed.
    let item: NSMenuItem
    private let action: () -> Void

    /// Creates a menu item that runs a closure.
    ///
    /// - Parameters:
    ///   - title: The item's localized title.
    ///   - run: What the item does.
    init(_ title: String, run: @escaping () -> Void) {
        self.action = run
        item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        super.init()
        item.target = self
        item.action = #selector(ChromiumMenuAction.run)
        item.representedObject = self
    }

    @objc private func run() { action() }

    /// Ends every action of a closed menu, with the words and links it kept.
    ///
    /// - Parameter menu: A menu whose items, or those of its submenus, hold their own actions.
    static func release(_ menu: NSMenu) {
        for item in menu.items {
            item.representedObject = nil
            if let submenu = item.submenu { release(submenu) }
        }
    }
}
