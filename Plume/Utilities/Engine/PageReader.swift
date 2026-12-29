import AppKit

/// Lets VoiceOver, Voice Control and other assistive apps read and use a Chromium page.
///
/// Nothing is collected until such an app looks inside the page. Chromium then describes the page, and Plume offers
/// each part as a native accessibility element. WebKit does all of this by itself.
@MainActor final class PageReader: NSObject, NSAccessibilityCustomRotorItemSearchDelegate {
    private(set) var outline = PageOutline()
    private var elements: [PageOutline.Place: PageElement] = [:]
    /// Whether an assistive app has asked for the page's contents.
    private(set) var active = false
    private var announcing: Task<Void, Never>?
    private var update: Update?
    // Large changes wait here for one task that reads them in order.
    private var waiting: [Data] = []
    private var reading: Task<Void, Never>?
    /// A change up to this size is read at once, which takes less time than handing it over.
    private static let small = 16_384
    /// The most bytes that wait.
    ///
    /// Beyond this it is quicker to ask for the page again.
    private static let backlog = 32 << 20
    private weak var view: ChromiumView?
    /// Starts or stops Chromium's descriptions.
    private let request: (Bool) -> Void

    /// What a change in several parts has touched so far.
    private struct Update {
        let tree: String
        let focus: PageOutline.Place?
        let root: PageOutline.Place?
        var nodes: Set<Int> = []
    }

    /// Prepares a reader without collecting anything.
    ///
    /// - Parameters:
    ///   - view: The view that shows the page.
    ///   - request: Asks the engine to start or stop.
    init(view: ChromiumView, request: @escaping (Bool) -> Void) {
        self.view = view
        self.request = request
        super.init()
    }

    /// Starts collecting, once.
    func start() {
        guard !active else { return }
        active = true
        request(true)
    }

    /// Forgets everything about the page and stops collecting.
    func stop() {
        forgetPage()
        guard active else { return }
        active = false
        request(false)
    }

    /// Forgets everything about the page, which is being replaced, and stays ready for the next one.
    func forgetPage() {
        announcing?.cancel()
        reading?.cancel()
        reading = nil
        waiting = []
        update = nil
        outline = PageOutline()
        forget { _ in true }
    }

    /// Asks a page that Chromium has just made to describe itself, if an assistive app is reading.
    ///
    /// Each new page starts silent, whatever the one before it was asked.
    func renew() {
        forgetPage()
        if active { request(true) }
    }

    /// Reads a change from the engine, a large one away from the main actor, and applies all of them in order.
    ///
    /// - Parameter data: One part of a change, as JSON.
    func receive(_ data: Data) {
        guard active else { return }
        if reading == nil, data.count <= Self.small {
            if let change = OutlineChange.read(data) { receive(change) }
            return
        }
        guard waiting.reduce(data.count, { $0 + $1.count }) <= Self.backlog else {
            request(false)
            return renew()
        }
        waiting.append(data)
        guard reading == nil else { return }
        reading = Task { [weak self] in
            while let next = self?.nextChange() {
                let change = await OutlineChange.decode(next)
                // Another page may have taken this one’s place meanwhile.
                guard !Task.isCancelled else { return }
                if let change { self?.receive(change) }
            }
            self?.reading = nil
        }
    }

    private func nextChange() -> Data? { waiting.isEmpty ? nil : waiting.removeFirst() }

    /// Applies a change from the engine and tells assistive apps about it.
    ///
    /// - Parameter change: One part of a change.
    func receive(_ change: OutlineChange) {
        guard active, let view else { return }
        // A long change comes in parts. What was true before the first one counts until the last.
        var update =
            self.update.flatMap { $0.tree == change.tree ? $0 : nil }
            ?? Update(tree: change.tree, focus: outline.focus, root: outline.root)
        for node in change.nodes ?? [] { update.nodes.insert(node.id) }
        outline.apply(change)
        guard change.end else { return self.update = update }
        self.update = nil
        let focus = update.focus
        let root = update.root
        if !update.nodes.isEmpty || outline.root != root { forget { outline[$0] == nil } }
        if root != outline.root { unsafe NSAccessibility.post(element: view, notification: .layoutChanged) }
        if let place = outline.focus, place != focus, view.isFocused, let element = shown(at: place) {
            unsafe NSAccessibility.post(element: element, notification: .focusedUIElementChanged)
        } else if let place = outline.focus, place.tree == update.tree, update.nodes.contains(place.id),
            let element = elements[place]
        {
            unsafe NSAccessibility.post(element: element, notification: .valueChanged)
            unsafe NSAccessibility.post(element: element, notification: .selectedTextChanged)
        }
        for event in change.events ?? [] where event.e == "alert" || event.e == "liveRegionChanged" {
            announce(.init(tree: change.tree, id: event.i), urgent: event.e == "alert")
        }
    }

    /// Follows the main document's scrolling, which Chromium reports apart from the rest.
    ///
    /// - Parameter place: The new scroll position in the page's own pixels, like every other place.
    func scrolled(to place: CGPoint) {
        guard active else { return }
        outline.scroll = place
    }

    /// Reads out an alert or a part the page marked as live.
    private func announce(_ place: PageOutline.Place, urgent: Bool) {
        let words = text(in: place, limit: 500)
        guard !words.isEmpty, let view, view.isFocused else { return }
        announcing?.cancel()
        // A page can change a live part many times at once. Only the last one is worth hearing.
        let document = outline.main
        announcing = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            // The keyboard or the page can have moved on meanwhile.
            guard let self, let view = self.view, view.isFocused, outline.main == document, let host = view.host else {
                return
            }
            unsafe NSAccessibility.post(
                element: host, notification: .announcementRequested,
                userInfo: [
                    .announcement: words,
                    .priority: (urgent ? NSAccessibilityPriorityLevel.high : .medium).rawValue,
                ])
        }
    }

    /// The text inside a part.
    ///
    /// - Parameters:
    ///   - place: The part.
    ///   - limit: The most characters returned.
    /// - Returns: The words in reading order.
    func text(in place: PageOutline.Place, limit: Int) -> String {
        var words = ""
        outline.walk(from: place) { _, node in
            guard words.count < limit else { return false }
            guard node.role == "staticText" else { return true }
            words += (words.isEmpty ? "" : " ") + node.name
            return false
        }
        return String(words.prefix(limit))
    }

    // MARK: Elements

    /// The window that shows the page.
    var window: NSWindow? { view?.host }

    /// The page itself, or nil before Chromium has described it.
    var page: PageElement? { outline.root.map { element(at: $0) } }

    /// The element with the keyboard.
    var focused: PageElement? { outline.focus.flatMap { shown(at: $0) } }

    /// The native element for a part, made when first needed.
    ///
    /// - Parameter place: The part.
    /// - Returns: Always the same element for the same part.
    func element(at place: PageOutline.Place) -> PageElement {
        if let element = elements[place] { return element }
        let element = PageElement(place, reader: self)
        elements[place] = element
        return element
    }

    /// The nearest part that is worth showing: itself or something around it.
    private func shown(at place: PageOutline.Place) -> PageElement? {
        var next: PageOutline.Place? = place
        for _ in 0..<512 {
            guard let place = next, let node = outline[place] else { return nil }
            if !PageRole.skips(node), !insideLeaf(place) { return element(at: place) }
            next = outline.parent(of: place)
        }
        return nil
    }

    private func insideLeaf(_ place: PageOutline.Place) -> Bool {
        var next = outline.parent(of: place)
        for _ in 0..<512 {
            guard let place = next, let node = outline[place] else { return false }
            if PageRole.isLeaf(node) { return true }
            next = outline.parent(of: place)
        }
        return false
    }

    /// The parts an assistive app sees inside another one.
    ///
    /// - Parameter place: The outer part.
    /// - Returns: Its contents, with plain layout boxes replaced by what is in them.
    func contents(of place: PageOutline.Place) -> [PageElement] {
        guard let node = outline[place], !PageRole.isLeaf(node) else { return [] }
        var found: [PageElement] = []
        for child in outline.children(of: place) {
            outline.walk(from: child) { place, node in
                guard PageRole.skips(node) else {
                    found.append(element(at: place))
                    return false
                }
                return !node.states.contains("invisible")
            }
        }
        return found
    }

    /// The element around another one.
    ///
    /// - Parameter place: The inner part.
    /// - Returns: The nearest shown part around it, or the view.
    func container(of place: PageOutline.Place) -> Any? {
        guard let parent = outline.parent(of: place) else { return view }
        return shown(at: parent) ?? view
    }

    /// Finds what is under a point.
    ///
    /// - Parameter point: A place on the screen.
    /// - Returns: The innermost shown part there.
    func element(atScreen point: NSPoint) -> PageElement? {
        guard var found = page else { return nil }
        for _ in 0..<512 {
            guard let inner = contents(of: found.place).last(where: { $0.accessibilityFrame().contains(point) }) else {
                return found
            }
            found = inner
        }
        return found
    }

    private lazy var rotors = PageRole.rotors.map {
        NSAccessibilityCustomRotor(rotorType: $0, itemSearchDelegate: self)
    }

    /// Stores what is around a part in its element, which AppKit then reads from there.
    ///
    /// - Parameter place: The part.
    func connect(_ place: PageOutline.Place) {
        let element = element(at: place)
        element.setAccessibilityChildren(contents(of: place))
        element.setAccessibilityParent(container(of: place))
        element.setAccessibilityWindow(window)
        element.setAccessibilityTopLevelUIElement(window)
        if place == outline.root { element.setAccessibilityCustomRotors(rotors) }
    }

    /// Drops elements, and their hold on each other.
    private func forget(where gone: (PageOutline.Place) -> Bool) {
        for (place, element) in elements where gone(place) {
            element.setAccessibilityChildren(nil)
            element.setAccessibilityParent(nil)
            element.setAccessibilityWindow(nil)
            element.setAccessibilityTopLevelUIElement(nil)
            element.setAccessibilityCustomRotors([])
            elements[place] = nil
        }
    }

    /// Finds the next heading, link or similar part for VoiceOver's rotor.
    ///
    /// - Parameters:
    ///   - rotor: The kind of part.
    ///   - parameters: Where to start, the direction and an optional text to match.
    /// - Returns: The next match, or nil at the end of the page.
    func rotor(
        _ rotor: NSAccessibilityCustomRotor,
        resultFor parameters: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        let start = (parameters.currentItem?.targetElement as? PageElement)?.place
        let filter = parameters.filterString
        let found = next(after: start, forward: parameters.searchDirection == .next) { node, place in
            guard PageRole.matches(node, rotor.type) else { return false }
            guard !filter.isEmpty else { return true }
            let words = node.name.isEmpty ? text(in: place, limit: 1000) : node.name
            return words.localizedCaseInsensitiveContains(filter)
        }
        guard let found else { return nil }
        let result = NSAccessibilityCustomRotor.ItemResult(targetElement: found)
        if found.accessibilityLabel()?.isEmpty != false { result.customLabel = found.accessibilityRoleDescription() }
        return result
    }

    /// The next part of a kind, for VoiceOver's rotor.
    ///
    /// - Parameters:
    ///   - place: Where to start, or nil to start at an end of the page.
    ///   - forward: Whether to look after it.
    ///   - matches: Whether a part is of the kind.
    /// - Returns: The first match in that direction.
    func next(after place: PageOutline.Place?, forward: Bool, matching matches: (PageNode, PageOutline.Place) -> Bool)
        -> PageElement?
    {
        guard let root = outline.root else { return nil }
        var before: PageOutline.Place?
        var after: PageOutline.Place?
        var passed = place == nil && forward
        outline.walk(from: root) { current, node in
            if current == place {
                passed = true
                return true
            }
            guard after == nil else { return false }
            if !PageRole.skips(node), matches(node, current) {
                if passed { after = after ?? current } else { before = current }
            }
            return !PageRole.isLeaf(node)
        }
        return (forward ? after : before).map { element(at: $0) }
    }

    // MARK: Acting

    /// A part's place on the page view, in its points.
    ///
    /// - Parameter place: The part.
    /// - Returns: The rectangle, which can lie outside the visible page.
    func frame(of place: PageOutline.Place) -> NSRect {
        guard let view, let box = outline.box(of: place) else { return .zero }
        let scale = max(1, view.pageScale)
        let page = CGRect(
            x: box.minX / scale, y: box.minY / scale, width: box.width / scale, height: box.height / scale)
        return page.applying(view.presentation)
    }

    /// The same place on the screen.
    ///
    /// - Parameter place: The part.
    /// - Returns: The rectangle in screen points.
    func screenFrame(of place: PageOutline.Place) -> NSRect {
        guard let view, let host = view.host else { return .zero }
        return host.convertToScreen(view.convert(frame(of: place), to: nil))
    }

    /// Whether the page still shows a part and accepts input.
    private var usable: Bool { active && view?.acceptsAssistance == true }

    /// Scrolls the page until a part is in view.
    ///
    /// - Parameter place: The part.
    /// - Returns: Whether it is in view afterwards.
    func reveal(_ place: PageOutline.Place) async -> Bool {
        for _ in 0..<4 {
            guard usable, let view, outline[place] != nil else { return false }
            let part = frame(of: place)
            guard part.width > 0, part.height > 0 else { return false }
            let middle = CGPoint(x: part.midX, y: part.midY)
            if view.bounds.insetBy(dx: 1, dy: 1).contains(middle) { return true }
            view.scrollPage(by: CGPoint(x: 0, y: view.bounds.midY - middle.y))
            for _ in 0..<20 where frame(of: place) == part {
                do { try await Task.sleep(for: .milliseconds(25)) } catch { return false }
            }
            if frame(of: place) == part { return false }
        }
        return false
    }

    /// Clicks a part, as VoiceOver's activation does.
    ///
    /// - Parameters:
    ///   - place: The part.
    ///   - secondary: Whether to open its menu instead.
    /// - Returns: Whether the click can be attempted.
    func press(_ place: PageOutline.Place, secondary: Bool = false) -> Bool {
        guard usable, let node = outline[place], !node.states.contains("disabled") else { return false }
        Task {
            guard await reveal(place), usable, let view, let now = outline[place], now.role == node.role,
                now.name == node.name
            else { return }
            // Something else can cover the part, such as a notice. Never click that instead.
            let point = CGPoint(x: frame(of: place).midX, y: frame(of: place).midY)
            guard let host = view.host, reaches(place, at: host.convertPoint(toScreen: view.convert(point, to: nil)))
            else { return }
            view.click(at: point, secondary: secondary)
        }
        return true
    }

    private func reaches(_ place: PageOutline.Place, at point: NSPoint) -> Bool {
        guard let hit = element(atScreen: point)?.place else { return false }
        for (inner, outer) in [(hit, place), (place, hit)] {
            var next: PageOutline.Place? = inner
            for _ in 0..<512 {
                guard let place = next else { break }
                if place == outer { return true }
                next = outline.parent(of: place)
            }
        }
        return outline[hit].map { !PageRole.isControl($0) } ?? false
    }
}
