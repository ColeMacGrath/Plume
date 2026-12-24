import AppKit

/// One part of a Chromium page as a native accessibility element.
///
/// It holds no copy of the page. Every answer comes from the reader's current outline, so a part the page removed
/// simply has nothing to say.
nonisolated final class PageElement: NSAccessibilityElement, NSAccessibilityElementProtocol {
    /// Which part this is.
    let place: PageOutline.Place
    private weak let reader: PageReader?

    /// Creates the element for a part.
    ///
    /// - Parameters:
    ///   - place: Which part it is.
    ///   - reader: The reader that knows the page.
    init(_ place: PageOutline.Place, reader: PageReader) {
        self.place = place
        self.reader = reader
        super.init()
    }

    /// Answers from the part's current state, or not at all once the page removed it.
    private func read<Value: Sendable>(_ answer: @MainActor (PageReader, PageNode) -> Value?) -> Value? {
        let place = place
        let reader = reader
        // AppKit asks every question on the main thread, but declares these methods without an actor.
        return MainActor.assumeIsolated {
            guard let reader, let node = reader.outline[place] else { return nil }
            return answer(reader, node)
        }
    }

    /// Brings the elements around this one up to date.
    ///
    /// Elements can't cross out of the main actor, so the reader stores them in this element's own properties.
    private func connect() { _ = read { [place] reader, _ in reader.connect(place) } }

    private func has(_ state: String) -> Bool { read { $1.states.contains(state) } ?? false }

    override func isAccessibilityElement() -> Bool { read { !PageRole.skips($1) } ?? false }
    override func accessibilityRole() -> NSAccessibility.Role? { read { PageRole.role($1) } ?? .unknown }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { read { PageRole.subrole($1) } }
    override func accessibilityRoleDescription() -> String? {
        read { PageRole.description($1) ?? PageRole.role($1).description(with: PageRole.subrole($1)) }
    }
    override func accessibilityFrame() -> NSRect {
        read { [place] reader, _ in reader.screenFrame(of: place) } ?? .zero
    }
    override func accessibilityParent() -> Any? {
        connect()
        return super.accessibilityParent()
    }
    override func accessibilityWindow() -> Any? {
        connect()
        return super.accessibilityWindow()
    }
    override func accessibilityTopLevelUIElement() -> Any? {
        connect()
        return super.accessibilityTopLevelUIElement()
    }
    override func accessibilityChildren() -> [Any]? {
        connect()
        return super.accessibilityChildren()
    }
    // The protocol for rotor results wants a value here. Websites have none to offer.
    override func accessibilityIdentifier() -> String { "" }
    override func accessibilityHelp() -> String? { read { $1.detail.isEmpty ? nil : $1.detail } }
    override func isAccessibilityEnabled() -> Bool { read { !$1.states.contains("disabled") } ?? false }
    override func isAccessibilityFocused() -> Bool {
        read { [place] reader, _ in reader.outline.focus == place } ?? false
    }
    override func isAccessibilityRequired() -> Bool { has("required") }
    override func isAccessibilitySelected() -> Bool { has("selected") }
    override func isAccessibilityExpanded() -> Bool { has("expanded") }

    override func accessibilityLabel() -> String? {
        read { [place] reader, node in
            guard node.role != "staticText" else { return nil }
            if !node.name.isEmpty { return node.name }
            // A heading, link or cell without a name of its own is named by its text.
            guard ["heading", "link", "cell", "gridCell"].contains(node.role) else { return nil }
            return reader.text(in: place, limit: 1000)
        }
    }

    override func accessibilityValue() -> Any? {
        let value: (any Sendable)? = read { _, node in
            switch node.role {
            case "staticText": return node.name
            case "heading": return node.level ?? 1
            case "checkBox", "switch", "radioButton", "toggleButton", "menuItemCheckBox", "menuItemRadio":
                return node.states.contains("mixed") ? 2 : node.states.contains("checked") ? 1 : 0
            case "tab": return node.states.contains("selected")
            // VoiceOver learns how long a password is, as in the Mac’s own fields, and nothing else.
            case _ where node.states.contains("protected"): return String(repeating: "•", count: node.value.count)
            default: return node.value.isEmpty && !PageRole.isField(node) ? nil : node.value
            }
        }
        return value
    }

    override func accessibilitySelectedTextRange() -> NSRange {
        read { PageRole.isField($1) ? $1.selection.map { NSRange($0) } : nil }
            ?? NSRange(location: NSNotFound, length: 0)
    }

    override func accessibilitySelectedText() -> String? {
        read { _, node in
            guard let selection = node.selection, !node.states.contains("protected") else { return nil }
            let text = node.value as NSString
            return selection.upperBound <= text.length ? text.substring(with: NSRange(selection)) : nil
        }
    }

    override func accessibilityNumberOfCharacters() -> Int {
        read { PageRole.isField($1) ? $1.value.utf16.count : nil } ?? 0
    }

    override func setAccessibilityFocused(_ focused: Bool) {
        guard focused else { return }
        _ = read { [place] reader, node in
            // Only a click can move Chromium's keyboard focus, and a click would also follow a link.
            if PageRole.isField(node) { return reader.press(place) }
            Task { _ = await reader.reveal(place) }
            return true
        }
    }

    override func accessibilityPerformPress() -> Bool { read { [place] reader, _ in reader.press(place) } ?? false }
    override func accessibilityPerformShowMenu() -> Bool {
        read { [place] reader, _ in reader.press(place, secondary: true) } ?? false
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        guard let node = read({ $1 }) else { return false }
        switch selector {
        case #selector(accessibilityPerformPress):
            return PageRole.isControl(node)
        case #selector(setAccessibilityFocused(_:)): return node.states.contains("focusable")
        case #selector(accessibilitySelectedText), #selector(accessibilitySelectedTextRange),
            #selector(accessibilityNumberOfCharacters):
            return PageRole.isField(node)
        case #selector(isAccessibilityExpanded):
            return node.states.contains("expanded") || node.states.contains("collapsed")
        default: return super.isAccessibilitySelectorAllowed(selector)
        }
    }

    override func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] {
        connect()
        return super.accessibilityCustomRotors()
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        var found = self
        for _ in 0..<512 {
            let parts = found.accessibilityChildren() as? [PageElement] ?? []
            // Later parts are drawn over earlier ones.
            guard let inner = parts.last(where: { $0.accessibilityFrame().contains(point) }) else { break }
            found = inner
        }
        return found
    }
}
