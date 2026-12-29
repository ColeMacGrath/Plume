import AppKit
import Observation
import XPC

/// One page of a Chrome extension, shown in a popup or in its own tab.
///
/// It can show only files from inside that extension. A link to a website opens an ordinary tab instead.
@Observable final class ChromePanel: ChromiumReceiver {
    /// The extension that owns the page.
    let details: ChromeExtension
    /// Whether the first document is still opening.
    private(set) var loading = true
    /// Whether the page couldn’t open or stopped.
    private(set) var unavailable = false
    /// The view that draws the page.
    let view = ChromiumView()

    /// Runs once when the page closes by itself, as popups do after a choice.
    @ObservationIgnored var onClose: (() -> Void)?
    /// Opens a website the page links to.
    @ObservationIgnored var openWebsite: ((WebAddress) -> Void)?
    /// Receives the size of the page’s content, only for popups.
    @ObservationIgnored var onFit: ((CGSize) -> Void)?

    @ObservationIgnored private let page = UUID().uuidString
    @ObservationIgnored private let path: String
    @ObservationIgnored private let space: UUID
    @ObservationIgnored private weak var storage: WebKitStorage?
    @ObservationIgnored private let popup: Bool
    @ObservationIgnored private var attached = false
    @ObservationIgnored private var created = false
    @ObservationIgnored private var committed = false
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var unfollow: () -> Void = {}
    @ObservationIgnored private var size: (width: Int64, height: Int64, scale: Double, rate: Int64)?

    /// Sizes Chrome gives popups, in points.
    static let smallest = CGSize(width: 25, height: 25)
    /// The largest popup, as in Chrome.
    static let largest = CGSize(width: 800, height: 600)

    /// Prepares a page without starting Chromium.
    ///
    /// - Parameters:
    ///   - details: The installed extension.
    ///   - path: A file inside it, which may carry a query and a fragment.
    ///   - space: The ordinary space whose copy of the extension answers.
    ///   - storage: That space’s website data and protection rules.
    ///   - popup: Whether the page decides its own size.
    init(_ details: ChromeExtension, path: String, space: UUID, storage: WebKitStorage, popup: Bool) {
        self.details = details
        self.path = path
        self.space = space
        self.storage = storage
        self.popup = popup
        view.setAccessibilityLabel(details.name)
        view.setAccessibilityIdentifier("chromeExtensionPage")
        view.send = { [weak self] operation, fill in self?.pass(operation, fill) }
        view.takesKeys = { [weak self] in self?.created == true }
        view.allowsAssistance = { [weak self] in self?.committed == true && self?.unavailable == false }
        view.onMenu = { [weak self] menu in self?.show(menu) }
    }

    /// Closes the page and frees its Chromium process.
    func close() {
        opening?.cancel()
        opening = nil
        unfollow()
        unfollow = {}
        guard attached else { return }
        attached = false
        created = false
        ChromiumEngine.shared.detach(page: page)
        view.clear()
    }

    private func pass(_ operation: String, _ fill: (inout XPCDictionary) -> Void) {
        if operation == ChromiumMessage.resize {
            var sent = XPCDictionary()
            fill(&sent)
            if let width: Int64 = sent["width"], let height: Int64 = sent["height"], let scale: Double = sent["scale"] {
                size = (width, height, scale, sent["rate"] ?? 60)
            }
        }
        if created {
            ChromiumEngine.shared.send(operation, page: page, fill)
            return
        }
        // The page is created once the view knows its size.
        guard operation == ChromiumMessage.resize, opening == nil, !unavailable else { return }
        guard size != nil, let storage, !storage.engines.temporary, !storage.engines.resetPending,
            ChromiumEngine.shared.attach(self, page: page)
        else {
            end()
            return
        }
        attached = true
        open()
    }

    private func open() {
        opening = Task { [weak self, page] in
            await ChromiumEngine.shared.waitForRestart(page: page)
            guard let self, !Task.isCancelled, attached, let size else { return }
            create(width: size.width, height: size.height, scale: size.scale, rate: size.rate)
        }
    }

    private func create(width: Int64, height: Int64, scale: Double, rate: Int64) {
        // The space’s protection rules come first, so nothing in the page can connect without them.
        guard let storage else { return end() }
        storage.prepareChromium(storage.chromiumContext, always: true)
        follow(storage)
        created = true
        ChromiumEngine.shared.send(ChromiumMessage.create, page: page) {
            $0["space"] = self.space.uuidString
            $0["private"] = false
            $0["blockThirdParty"] = storage.engines.blockThirdParty != false
            $0["url"] = "about:blank"
            $0["extension"] = self.details.id
            $0["fits"] = self.popup
            $0["scriptsEnabled"] = true
            $0["width"] = width
            $0["height"] = height
            $0["scale"] = scale
            $0["rate"] = rate
            $0["visible"] = true
        }
        view.renewPage()
        ChromiumEngine.shared.send(ChromiumMessage.navigate, page: page) {
            $0["url"] = "chrome-extension://\(self.details.id)/\(self.path)"
            $0["http"] = false
        }
    }

    // New rules can’t move the page’s open connections, so it closes with them.
    private func follow(_ storage: WebKitStorage) {
        unfollow()
        guard let controller = storage.proxy?.controller else { return }
        let rules = storage.chromiumPolicy.rules
        let token = controller.addObserver { [weak self, weak storage] in
            guard let self, storage?.chromiumPolicy.rules != rules else { return }
            end()
        }
        unfollow = { [weak controller] in controller?.removeObserver(token) }
    }

    func receive(_ operation: String, _ message: ChromiumEvent) {
        guard attached else { return }
        switch operation {
        case ChromiumMessage.frame: view.show(message, popupFrame: false)
        case ChromiumMessage.popup: view.show(message, popupFrame: true)
        case ChromiumMessage.state:
            // Chromium reports the address and the end of loading separately, first for the blank page before this one.
            if message.url()?.scheme == "chrome-extension" { committed = true }
            if committed, message.flag("loading") == false { loading = false }
        case ChromiumMessage.cursor:
            if let type = message.integer("type", in: 0...100) {
                view.setCursor(ChromiumView.cursor(message) ?? ChromiumView.cursor(type))
            }
        case ChromiumMessage.unusedKey:
            if let id = message.integer("id", in: 1...Int64.max) { view.unused(id) }
        case ChromiumMessage.drag: view.drag(message)
        case ChromiumMessage.outline:
            if let change = message.outline { view.reader.receive(change) }
            if let x = message.number("x", in: 0...1e8), let y = message.number("y", in: 0...1e8) {
                view.reader.scrolled(to: CGPoint(x: x, y: y))
            }
        case ChromiumMessage.composition:
            let bound = Double(ChromiumMessage.viewPoints)
            if let x = message.number("x", in: -bound...bound), let y = message.number("y", in: -bound...bound),
                let width = message.number("width", in: 0...bound), let height = message.number("height", in: 0...bound)
            {
                view.setComposition(NSRect(x: x, y: y, width: width, height: height))
            }
        case ChromiumMessage.fit:
            guard popup,
                let width = message.number("width", in: 1...Double(ChromiumMessage.viewPoints)),
                let height = message.number("height", in: 1...Double(ChromiumMessage.viewPoints))
            else { return }
            onFit?(
                CGSize(
                    width: min(max(width, Self.smallest.width), Self.largest.width),
                    height: min(max(height, Self.smallest.height), Self.largest.height)))
        case ChromiumMessage.openTab: visit(message.url())
        case ChromiumMessage.blocked: visit(message.url())
        case ChromiumMessage.dialog: ask(message)
        case ChromiumMessage.menu: menu(message)
        case ChromiumMessage.failure, ChromiumMessage.crashed, ChromiumMessage.closed: end()
        case "upload", "media":
            // Extensions can’t ask for devices or files through Plume’s website prompts.
            guard let id = message.integer("id", in: 1...Int64.max) else { return }
            ChromiumEngine.shared.send("answer", page: page) {
                $0["id"] = id
                $0["accept"] = false
            }
        default: break
        }
    }

    func engineRestarting() {
        // A settings tab opens again like any page. A popup closes, and so does a page of an extension that is off.
        guard attached, !popup, ChromeTabs.shared.find(details.id) != nil else { return engineEnded() }
        opening?.cancel()
        view.awaitPage()
        created = false
        committed = false
        loading = true
        open()
    }

    func engineEnded() {
        attached = false
        created = false
        end()
    }

    private func end() {
        close()
        unavailable = true
        loading = false
        let finish = onClose
        onClose = nil
        finish?()
    }

    private func visit(_ url: URL?) {
        guard let address = url.flatMap({ WebAddress.submitted($0, clean: false) }) else { return }
        openWebsite?(address)
    }

    private func ask(_ message: ChromiumEvent) {
        let kind = message.string("kind", limit: 16)
        func reply(_ accept: Bool, _ text: String = "") {
            ChromiumEngine.shared.send(ChromiumMessage.dialogReply, page: page) {
                $0["accept"] = accept
                $0["text"] = text
            }
        }
        guard let window = view.host, let text = message.string("message", limit: ChromiumMessage.text),
            kind == "alert" || kind == "confirm" || kind == "prompt"
        else { return reply(false) }
        let alert = NSAlert()
        alert.messageText = details.name
        alert.informativeText = PageQuestion.clean(text)
        alert.addButton(withTitle: String(localized: "OK"))
        if kind != "alert" { alert.addButton(withTitle: String(localized: "Cancel")) }
        var field: NSTextField?
        if kind == "prompt" {
            let input = NSTextField(string: PageQuestion.clean(message.string("text", limit: 1024) ?? ""))
            input.frame.size.width = 240
            input.setAccessibilityLabel(PageQuestion.clean(text))
            alert.accessoryView = input
            field = input
        }
        alert.beginSheetModal(for: window) { response in
            reply(response == .alertFirstButtonReturn, field?.stringValue ?? "")
        }
    }

    private func menu(_ message: ChromiumEvent) {
        let bound = Double(ChromiumMessage.viewPoints)
        guard let x = message.number("x", in: 0...bound), let y = message.number("y", in: 0...bound) else { return }
        show(
            ChromiumMenu(
                point: CGPoint(x: x, y: y), link: nil,
                selection: message.string("selection", limit: ChromiumMessage.text) ?? "", image: nil, document: nil,
                editable: message.flag("editable") == true))
    }

    // Editing only. The page’s own links and buttons already work.
    private func show(_ item: ChromiumMenu) {
        let menu = NSMenu()
        if item.editable {
            menu.addItem(
                withTitle: String(localized: "Cut"), action: #selector(ChromiumView.cut(_:)), keyEquivalent: "")
        }
        if item.editable || !item.selection.isEmpty {
            menu.addItem(
                withTitle: String(localized: "Copy"), action: #selector(ChromiumView.copy(_:)), keyEquivalent: "")
        }
        if item.editable {
            menu.addItem(
                withTitle: String(localized: "Paste"), action: #selector(ChromiumView.paste(_:)), keyEquivalent: "")
        }
        guard !menu.items.isEmpty else { return }
        for entry in menu.items { entry.target = view }
        menu.popUp(positioning: nil, at: item.point, in: view)
    }
}

/// Shows an extension’s popup beside the page it was opened from.
final class ChromePopup: NSObject, NSPopoverDelegate {
    /// The only popup, because Chrome also closes one before opening another.
    static let shared = ChromePopup()

    /// Whether a popup is on screen.
    var isOpen: Bool { popover != nil }

    private var popover: NSPopover?
    private var panel: ChromePanel?
    private var closedAt: (id: String, time: ContinuousClock.Instant)?

    /// Opens a popup, or closes it when the same button is chosen again.
    ///
    /// - Parameters:
    ///   - panel: A new page made for a popup.
    ///   - source: The visible page, which gives the popup its place.
    ///   - keyboard: Whether it takes the keyboard, which only a click may give away.
    ///   - open: Opens a website the popup links to.
    /// - Returns: False when the page isn’t on screen.
    @discardableResult
    func show(
        _ panel: ChromePanel, from source: NSView, keyboard: Bool, open: @escaping (WebAddress) -> Void
    ) -> Bool {
        let again = closedAt.map { $0.id == panel.details.id && $0.time.duration(to: .now) < .milliseconds(300) }
        close()
        // The click that reopens the menu has just closed this popup.
        guard again != true else { return true }
        guard let content = unsafe source.window?.contentView, !source.isHiddenOrHasHiddenAncestor else { return false }
        let visible = source.convert(source.visibleRect, to: content).intersection(content.bounds)
        guard visible.width >= 2, visible.height >= 2 else { return false }
        let y = content.isFlipped ? visible.minY + 24 : visible.maxY - 24
        let holder = NSViewController()
        panel.view.frame.size = ChromePanel.smallest
        holder.view = panel.view
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = holder
        popover.contentSize = CGSize(width: 320, height: 200)
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.delegate = self
        panel.onFit = { [weak popover] size in
            if popover?.contentSize != size { popover?.contentSize = size }
        }
        panel.onClose = { [weak self] in self?.close() }
        panel.openWebsite = { [weak self] address in
            self?.close()
            open(address)
        }
        self.popover = popover
        self.panel = panel
        popover.show(
            relativeTo: NSRect(x: visible.minX + 1, y: y, width: 1, height: 1), of: content, preferredEdge: .maxX)
        guard popover.isShown else {
            close()
            return false
        }
        if keyboard { panel.view.host?.makeFirstResponder(panel.view) }
        return true
    }

    /// Closes the visible popup, if any.
    func close() {
        let open = popover
        popover = nil
        open?.close()
        panel?.onClose = nil
        panel?.close()
        panel = nil
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        if let panel { closedAt = (panel.details.id, .now) }
        close()
    }
}
