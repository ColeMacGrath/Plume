import CoreGraphics
import Foundation
import Observation

/// One browser window that Chrome extensions may see.
///
/// Only ordinary windows register. Private windows never do.
protocol ChromeWindow: AnyObject {
    /// The page shown in this window, if any.
    var visiblePage: PageNavigation? { get }

    /// The order of a page’s tab in the sidebar.
    ///
    /// - Parameter page: A live page.
    /// - Returns: Its position and whether it is pinned, or nil if the page isn’t in this window.
    func place(of page: PageNavigation) -> (index: Int, pinned: Bool)?

    /// Opens a website for an extension.
    ///
    /// - Parameters:
    ///   - address: A checked website, or nil for an empty tab.
    ///   - selecting: Whether the new tab becomes visible. Otherwise it stays asleep until chosen.
    /// - Returns: The new tab, or nil when the window can’t add one.
    func openTab(_ address: WebAddress?, selecting: Bool) -> UUID?

    /// Whether a tab is still in this window.
    ///
    /// - Parameter tab: A tab that this window opened.
    /// - Returns: False once it was closed or moved to another window.
    func holds(tab: UUID) -> Bool

    /// Closes one tab as if the person had closed it, so it can be reopened.
    ///
    /// - Parameter tab: A tab that this window opened, even one that never loaded.
    func close(tab: UUID)

    /// Shows a page’s tab.
    ///
    /// - Parameter page: A live page in this window.
    func show(_ page: PageNavigation)

    /// Closes a page’s tab as if the person had closed it, so it can be reopened.
    ///
    /// - Parameter page: A live page in this window.
    func close(_ page: PageNavigation)

    /// Opens one of an extension’s own pages in a tab.
    ///
    /// - Parameters:
    ///   - path: A page inside the extension, which may carry a query and a fragment.
    ///   - extension: The extension that asked.
    /// - Returns: The tab that shows it, or nil when the window can’t.
    func openPage(_ path: String, of extension: ChromeExtension) -> UUID?
}

/// Answers what Chrome extensions ask about Plume’s Chromium tabs, windows, toolbar buttons and menus.
///
/// Chromium leaves these to the browser around it. Requests come from ``ChromeExtension/support`` through the
/// engine, which names the extension and its space. The script can’t be trusted, so each answer is limited here:
/// an extension sees only live Chromium tabs in the same space, and reads an address or title only with the access
/// shown when it was installed.
@Observable final class ChromeTabs {
    /// The app’s only registry, since the engine is one process.
    static let shared = ChromeTabs()

    /// A refusal that the extension’s script receives as an error.
    struct Refusal: Error, Equatable {
        /// Text in Chrome’s own words where one exists, because extensions compare it.
        let message: String
    }

    /// An item an extension added to the page menu.
    struct Menu: Equatable {
        /// The extension’s identifier for the item.
        let id: String
        var parent: String?
        var title: String
        var kind: String
        var contexts: Set<String>
        var checked: Bool
        var enabled: Bool
        var visible: Bool
        var documents: [String]
        // The script may use numbers, and expects the same kind back.
        fileprivate let number: Bool
    }

    /// What an extension’s toolbar button shows.
    struct Button: Equatable {
        var badge = ""
        var title: String?
        /// The popup’s path.
        ///
        /// An empty path means a click goes to the extension instead.
        var popup: String?
        var enabled = true
        /// A small PNG the extension drew, or nil for the icon in its package.
        var icon: Data?
    }

    /// Optional access that an extension asks for while it runs.
    struct Request: Equatable, Identifiable {
        let client: ChromeExtension
        /// Only what it doesn’t have yet.
        let permissions: [String]
        let origins: [String]
        var id: String { client.id }
    }

    private final class Entry {
        let id: Int
        let window: UUID
        let space: String
        weak var page: PageNavigation?
        let command: (PageCommand) -> Void
        let picture: () -> CGImage?
        var url: URL?
        var title = ""
        var loading = true

        init(
            id: Int, window: UUID, space: String, page: PageNavigation, picture: @escaping () -> CGImage?,
            command: @escaping (PageCommand) -> Void
        ) {
            self.id = id
            self.window = window
            self.space = space
            self.page = page
            self.picture = picture
            self.command = command
        }
    }

    private struct Owner {
        weak var window: (any ChromeWindow)?
        let number: Int
    }

    /// One extension in one space, because each space runs its own copy.
    private struct Copy: Hashable {
        let id: String
        let space: String
    }

    private struct Grant: Equatable {
        let tab: Int
        let url: URL?
    }

    /// Finds an installed extension by its identifier.
    @ObservationIgnored var find: (String) -> ChromeExtension? = { _ in nil }
    /// Sends one JSON event to an extension’s worker in one space.
    @ObservationIgnored var deliver: (_ extension: String, _ space: String, _ event: Data) -> Void = { _, _, _ in }
    /// Remembers which events wake an extension, because its worker may sleep through a relaunch.
    @ObservationIgnored var remember: (_ extension: String, _ events: Set<String>) -> Void = { _, _ in }

    /// The keys that run each command of an extension.
    @ObservationIgnored var keys: (_ extension: String) -> [String: ChromeShortcut] = { _ in [:] }
    /// Asks the person about optional access over the window in use.
    ///
    /// Nil refuses every request.
    @ObservationIgnored var decide: ((Request) async -> Bool)?

    @ObservationIgnored private var deciding = false
    @ObservationIgnored private var refusals: [String: (count: Int, last: ContinuousClock.Instant)] = [:]
    @ObservationIgnored private var pictures: [ContinuousClock.Instant] = []
    @ObservationIgnored private var tabs: [Int: Entry] = [:]
    @ObservationIgnored private var windows: [UUID: Owner] = [:]
    // The window in use, and the one used last, which Chrome calls the current one.
    @ObservationIgnored private var focused: UUID?
    @ObservationIgnored private var latest: UUID?
    @ObservationIgnored private var shown: [UUID: Int] = [:]
    @ObservationIgnored private var grants: [Copy: Grant] = [:]
    @ObservationIgnored private var interests: [String: Set<String>] = [:]
    @ObservationIgnored private var pageInterests: [String: Set<String>] = [:]
    private var buttons: [Copy: Button] = [:]
    private var tabButtons: [Copy: [Int: Button]] = [:]
    @ObservationIgnored private var opened: [String: [ContinuousClock.Instant]] = [:]
    @ObservationIgnored private var nextWindow = 1
    // Tabs that an extension opened as a window of its own, by the window that holds them.
    @ObservationIgnored private var separate: [Copy: [UUID: [UUID]]] = [:]
    @ObservationIgnored private var started: ContinuousClock.Instant?
    @ObservationIgnored private var welcomed: Set<String> = []
    // In the order they were added.
    @ObservationIgnored private var menus: [Copy: [Menu]] = [:]

    // MARK: What Plume reports

    /// Makes an ordinary window known.
    ///
    /// - Parameters:
    ///   - window: The window’s model, held weakly.
    ///   - id: The identity its pages carry.
    func register(_ window: any ChromeWindow, id: UUID) {
        if windows[id] == nil {
            windows[id] = Owner(window: window, number: nextWindow)
            nextWindow += 1
        }
    }

    /// Forgets a window after its pages closed.
    ///
    /// - Parameter id: The identity passed to ``register(_:id:)``.
    func unregister(_ id: UUID) {
        windows[id] = nil
        shown[id] = nil
        for copy in separate.keys { separate[copy]?[id] = nil }
        if focused == id { focused = nil }
        if latest == id { latest = nil }
    }

    /// Adds a page once Chromium has created its browser.
    ///
    /// - Parameters:
    ///   - page: The page’s status.
    ///   - id: Chromium’s own number for the tab, which other extension functions also use.
    ///   - window: The window that owns the page.
    ///   - space: The saved Chromium profile.
    ///   - picture: Copies what the page shows now.
    ///   - command: Runs a navigation in the page.
    func opened(
        _ page: PageNavigation, id: Int, window: UUID, space: String, picture: @escaping () -> CGImage? = { nil },
        command: @escaping (PageCommand) -> Void
    ) {
        guard windows[window] != nil, tabs[id] == nil else { return }
        let entry = Entry(id: id, window: window, space: space, page: page, picture: picture, command: command)
        tabs[id] = entry
        send("tabs.onCreated", in: space) { self.describe(entry, for: $0).map { [$0] } }
        if windows[window]?.window?.visiblePage === page { select(page, focused: focused == window) }
    }

    /// Reports a committed address, a title or the end of loading.
    ///
    /// - Parameters:
    ///   - page: A page passed to ``opened(_:id:window:space:picture:command:)``.
    ///   - url: The committed address.
    ///   - title: The document’s title.
    ///   - loading: Whether the page is still loading.
    func changed(_ page: PageNavigation, url: URL?, title: String, loading: Bool) {
        guard let entry = entry(page) else { return }
        let old = (entry.url, entry.title, entry.loading)
        guard old != (url, title, loading) else { return }
        entry.url = url
        entry.title = title
        entry.loading = loading
        if old.0?.absoluteString != url?.absoluteString {
            // Access given by a click covers one document only.
            for (copy, grant) in grants where grant.tab == entry.id && !sameSite(grant.url, url) { grants[copy] = nil }
            forgetButtons(on: entry.id)
        }
        send("tabs.onUpdated", in: entry.space) { client in
            guard let tab = self.describe(entry, for: client) else { return nil }
            var change: [String: Any] = [:]
            if old.2 != loading { change["status"] = tab["status"] }
            if old.0 != url, let shown = tab["url"] { change["url"] = shown }
            if old.1 != title, let shown = tab["title"] { change["title"] = shown }
            return change.isEmpty ? nil : [entry.id, change, tab]
        }
    }

    /// Reports the visible page and whether its window has the keyboard.
    ///
    /// - Parameters:
    ///   - page: The visible page.
    ///   - focused: Whether this is the front browser window.
    func select(_ page: PageNavigation, focused: Bool) {
        guard let entry = entry(page), let owner = windows[entry.window], owner.window?.visiblePage === page else {
            return
        }
        let number = owner.number
        if shown[entry.window] != entry.id {
            shown[entry.window] = entry.id
            send("tabs.onActivated", in: entry.space) { _ in [["tabId": entry.id, "windowId": number]] }
        }
        guard focused else {
            if self.focused == entry.window { self.focused = nil }
            return
        }
        self.focused = entry.window
        if latest != entry.window {
            latest = entry.window
            send("windows.onFocusChanged", in: entry.space) { _ in [number] }
        }
    }

    /// Forgets a page that closed or went to sleep.
    ///
    /// - Parameter page: The page’s status.
    func closed(_ page: PageNavigation) {
        guard let entry = entry(page) else { return }
        tabs[entry.id] = nil
        if shown[entry.window] == entry.id { shown[entry.window] = nil }
        for (copy, grant) in grants where grant.tab == entry.id { grants[copy] = nil }
        forgetButtons(on: entry.id)
        let closing = !tabs.values.contains { $0.window == entry.window }
        send("tabs.onRemoved", in: entry.space) { _ in
            let details: [String: Any] = [
                "windowId": self.windows[entry.window]?.number ?? -1, "isWindowClosing": closing,
            ]
            return [entry.id, details]
        }
    }

    /// Notes that Chromium started, which runs every extension’s installation code again in each space.
    ///
    /// Many extensions open a welcome page then. Only one the person just added may do so, once.
    ///
    /// - Parameter added: The extension added before this start, if any.
    func engineStarted(added: String?) {
        started = .now
        // The scripts that knew these windows are gone.
        separate = [:]
        welcomed = Set([added].compactMap { $0 })
    }

    /// Restores which events an installed extension listens to.
    ///
    /// - Parameters:
    ///   - extension: Its identifier.
    ///   - events: Names saved through ``remember``.
    func restore(_ extension: String, events: Set<String>) { interests[`extension`] = events }

    /// Forgets everything about an extension that was removed.
    ///
    /// - Parameter extension: Its identifier.
    func remove(_ extension: String) {
        silence(`extension`)
        interests[`extension`] = nil
        pageInterests[`extension`] = nil
        opened[`extension`] = nil
    }

    /// Forgets the button, menus and access of an extension that was turned off, and keeps which events wake it.
    ///
    /// - Parameter extension: Its identifier.
    func silence(_ extension: String) {
        for copy in grants.keys where copy.id == `extension` { grants[copy] = nil }
        for copy in buttons.keys where copy.id == `extension` { buttons[copy] = nil }
        for copy in tabButtons.keys where copy.id == `extension` { tabButtons[copy] = nil }
        for copy in menus.keys where copy.id == `extension` { menus[copy] = nil }
        for copy in separate.keys where copy.id == `extension` { separate[copy] = nil }
    }

    // MARK: What the person does

    /// The state of an extension’s button for one page.
    ///
    /// - Parameters:
    ///   - client: The extension.
    ///   - page: The visible page, whose space has its own copy of the extension.
    /// - Returns: Its badge, title and popup.
    func button(_ client: ChromeExtension, on page: PageNavigation) -> Button {
        let entry = entry(page)
        let copy = entry.map { Copy(id: client.id, space: $0.space) }
        let shared = copy.flatMap { buttons[$0] } ?? Button()
        var button = copy.flatMap { copy in entry.flatMap { tabButtons[copy]?[$0.id] } } ?? shared
        button.icon = button.icon ?? shared.icon
        button.popup = button.popup ?? client.popup
        button.title = button.title ?? client.name
        return button
    }

    /// Lets an extension read the visible page after a click on its button or menu item, until that page changes site.
    ///
    /// - Parameters:
    ///   - client: The extension the person chose.
    ///   - page: The visible page.
    func grant(_ client: ChromeExtension, on page: PageNavigation) {
        guard client.permissions.contains("activeTab"), let entry = entry(page) else { return }
        grants[Copy(id: client.id, space: entry.space)] = Grant(tab: entry.id, url: entry.url)
    }

    /// Reports a click on a button without a popup.
    ///
    /// - Parameters:
    ///   - client: The extension.
    ///   - page: The visible page.
    func click(_ client: ChromeExtension, on page: PageNavigation) {
        guard let entry = entry(page) else { return }
        grant(client, on: page)
        guard let tab = describe(entry, for: client) else { return }
        send("action.onClicked", [tab], to: client.id, in: entry.space)
    }

    /// Reports the keys of a command, which also count as a click for access to the visible page.
    ///
    /// - Parameters:
    ///   - command: A command that the extension declares.
    ///   - client: The extension.
    ///   - page: The visible page.
    func press(_ command: String, of client: ChromeExtension, on page: PageNavigation) {
        guard let entry = entry(page) else { return }
        grant(client, on: page)
        guard let tab = describe(entry, for: client) else { return }
        send("commands.onCommand", [command, tab], to: client.id, in: entry.space)
    }

    /// The items an extension adds to the menu of a page.
    ///
    /// - Parameters:
    ///   - client: The extension.
    ///   - page: The page with the menu.
    ///   - contexts: What was clicked, in Chrome’s words, such as `link` or `selection`.
    /// - Returns: Visible items for this page. Separators and parents are included.
    func items(_ client: ChromeExtension, on page: PageNavigation, contexts: Set<String>) -> [Menu] {
        guard let entry = entry(page), let url = entry.url else { return [] }
        return (menus[Copy(id: client.id, space: entry.space)] ?? []).filter { item in
            item.visible && (item.contexts.contains("all") || !item.contexts.isDisjoint(with: contexts))
                && (item.documents.isEmpty || item.documents.contains { ChromeExtension.pattern($0, covers: url) })
        }
    }

    /// Reports a chosen menu item.
    ///
    /// - Parameters:
    ///   - item: The chosen item.
    ///   - client: The extension that added it.
    ///   - page: The page with the menu.
    ///   - details: What was clicked, such as `linkUrl` and `selectionText`.
    func choose(_ item: Menu, of client: ChromeExtension, on page: PageNavigation, details: [String: Any]) {
        guard let entry = entry(page) else { return }
        let copy = Copy(id: client.id, space: entry.space)
        guard var items = menus[copy], let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        grant(client, on: page)
        guard let tab = describe(entry, for: client) else { return }
        var details = details
        details["menuItemId"] = item.number ? Int(item.id) as Any : item.id
        if let parent = item.parent { details["parentMenuItemId"] = item.number ? Int(parent) as Any : parent }
        details["editable"] = details["editable"] ?? false
        details["pageUrl"] = tab["url"]
        if item.kind == "checkbox" || item.kind == "radio" {
            details["wasChecked"] = item.checked
            let checked = item.kind == "radio" || !item.checked
            if item.kind == "radio" {
                for other in items.indices where items[other].kind == "radio" && items[other].parent == item.parent {
                    items[other].checked = false
                }
            }
            items[index].checked = checked
            menus[copy] = items
            details["checked"] = checked
        }
        send("contextMenus.onClicked", [details, tab], to: client.id, in: entry.space)
    }

    // MARK: What extensions ask

    /// Answers one request.
    ///
    /// - Parameters:
    ///   - method: The function’s name.
    ///   - values: Its arguments as a JSON array, still untrusted.
    ///   - extension: The caller, named by Chromium.
    ///   - space: The caller’s profile, named by the engine.
    ///   - page: Whether the person has just used the extension’s own page that asked, as the engine reports it.
    /// - Returns: A JSON object with either `value` or `error`.
    func answer(
        _ method: String, _ values: Data, from extension: String, in space: String, page: Bool = false
    ) async -> Data {
        var reply: [String: Any] = [:]
        do {
            guard let client = find(`extension`),
                let values = try? JSONSerialization.jsonObject(with: values) as? [Any]
            else { throw Refusal(message: "Plume can’t answer this extension.") }
            switch method {
            case "permissions.request": reply["value"] = try await request(values.first, client, space, page: page)
            case "tabs.captureVisibleTab": return try await picture(values, client, space)
            default: if let value = try run(method, values, client, space) { reply["value"] = value }
            }
        } catch {
            reply["error"] = (error as? Refusal)?.message ?? "Plume couldn’t do this."
        }
        return (try? JSONSerialization.data(withJSONObject: reply))
            ?? Data(#"{"error":"Plume couldn’t do this."}"#.utf8)
    }

    private func run(_ method: String, _ values: [Any], _ client: ChromeExtension, _ space: String) throws -> Any? {
        let first = values.first
        switch method {
        case "tabs": return snapshot(client, space)
        case "listen": listen(values, client.id)
        case "tabs.getCurrent": return nil
        case "tabs.get":
            let entry = try first is NSNull ? front(space)?.window.visiblePage.flatMap(entry) : tab(first, space)
            guard let entry, entry.space == space, let found = describe(entry, for: client) else {
                throw Refusal(message: "No active tab.")
            }
            return found
        case "tabs.create": return try create(values, client, space)
        case "windows.create": return try createWindow(values, client, space)
        case "windows.remove": try removeWindow(first, client, space)
        case "tabs.update": try update(values, client, space)
        case "tabs.remove":
            guard let ids = first as? [Any], ids.count <= 256 else { throw Refusal(message: "Invalid tab.") }
            let found = try ids.map { try tab($0, space) }
            for entry in found { entry.page.map { windows[entry.window]?.window?.close($0) } }
        case "tabs.reload": try tab(first, space).command(.reload)
        case "tabs.getZoom": return Double(try tab(first, space).page?.zoom ?? 100) / 100
        case "tabs.setZoom":
            guard let factor = values.dropFirst().first as? Double, factor == 0 || (0.25...5).contains(factor) else {
                throw Refusal(message: "Invalid zoom.")
            }
            zoom(try tab(first, space), to: factor == 0 ? 100 : Int((factor * 100).rounded()))
        case "tabs.goBack": try tab(first, space).command(.back)
        case "tabs.goForward": try tab(first, space).command(.forward)
        case "windows.focus":
            guard let number = first as? Int,
                let entry = tabs.values.first(where: { windows[$0.window]?.number == number && $0.space == space })
            else { throw Refusal(message: "No window with id: \(first ?? "").") }
            if let window = windows[entry.window]?.window, let page = window.visiblePage { window.show(page) }
        case "runtime.openOptionsPage":
            guard let path = client.options else { throw Refusal(message: "Could not create an options page.") }
            guard front(space)?.window.openPage(path, of: client) != nil else {
                throw Refusal(message: "No current window.")
            }
        case "action.openPopup":
            // An extension may open only its own popup, and only over the window in use. Nobody clicked, so it learns
            // nothing about the page.
            guard let front = front(space), front.id == focused, let page = front.window.visiblePage,
                entry(page)?.space == space, page.openExtension?(client, false) == true
            else {
                throw Refusal(message: "Could not find an active browser window.")
            }
        case "commands.getAll":
            let keys = keys(client.id)
            return client.commands.map {
                ["name": $0.id, "description": $0.title, "shortcut": keys[$0.id]?.title ?? ""]
            }
        case let name where name.hasPrefix("action."): change(String(name.dropFirst(7)), first, client.id, space)
        case let name where name.hasPrefix("contextMenus."):
            guard client.permissions.contains("contextMenus") else { throw Refusal(message: "Missing permission.") }
            arrange(String(name.dropFirst(13)), values, client.id, space)
        default: throw Refusal(message: "\(method) isn’t available in Plume.")
        }
        return nil
    }

    /// Asks the person for optional access that the developer declared.
    ///
    /// A script can’t give itself anything here. Only a page of the extension that the person has just used may ask, one
    /// question at a time.
    /// Three refusals end its questions until Plume opens again. Scripts that no store reviewed are never offered,
    /// because that switch exists only in Settings.
    private func request(_ value: Any?, _ client: ChromeExtension, _ space: String, page: Bool) async throws -> Bool {
        let wanted = value as? [String: Any] ?? [:]
        let permissions = wanted["permissions"] as? [String] ?? []
        let origins = wanted["origins"] as? [String] ?? []
        guard permissions.count <= 64, origins.count <= 64,
            (permissions + origins).allSatisfy({ $0.utf8.count <= 512 })
        else { throw Refusal(message: "Invalid permissions.") }
        // Even beside other access, so no answer can sound like an agreement to scripts.
        guard !permissions.contains(ChromeExtension.userScripts) else { return false }
        var seen: Set<String> = []
        let more = permissions.filter { !client.permissions.contains($0) && seen.insert($0).inserted }
        let sites = origins.filter { origin in
            !client.sites.contains { ChromeExtension.pattern(origin, isWithin: $0) } && seen.insert(origin).inserted
        }
        if more.isEmpty, sites.isEmpty { return true }
        let undeclared = Set(more).subtracting(client.optionalPermissions)
        guard undeclared.isSubset(of: ChromeExtension.outside.union(["privacy"])),
            sites.allSatisfy({ site in
                client.optionalSites.contains { ChromeExtension.pattern(site, isWithin: $0) }
            })
        else { throw Refusal(message: "Only permissions specified in the manifest may be requested.") }
        // Plume leaves out what it never allows. The answer is the same as a person’s refusal.
        guard undeclared.isEmpty else { return false }
        guard page else { throw Refusal(message: "This function must be called during a user gesture") }
        guard !deciding, let decide, front(space) != nil else { return false }
        let now = ContinuousClock.now
        if let earlier = refusals[client.id],
            earlier.count >= 3 || earlier.last.duration(to: now) < .seconds(2)
        {
            return false
        }
        deciding = true
        defer { deciding = false }
        let agreed = await decide(Request(client: client, permissions: more, origins: sites))
        if !agreed { refusals[client.id] = ((refusals[client.id]?.count ?? 0) + 1, .now) }
        return agreed
    }

    /// The window an extension named, which must belong to its space, or the one in use.
    private func window(_ number: Any?, _ space: String) throws -> (window: any ChromeWindow, id: UUID) {
        guard let number, !(number is NSNull) else {
            guard let front = front(space) else { throw Refusal(message: "No current window.") }
            return front
        }
        guard let number = number as? Int,
            let id = tabs.values.first(where: { $0.space == space && windows[$0.window]?.number == number })?.window,
            let window = windows[id]?.window
        else { throw Refusal(message: "No window with id: \(number).") }
        return (window, id)
    }

    /// The visible page of a window, if this extension may take its picture now.
    private func capturable(
        _ target: (window: any ChromeWindow, id: UUID), _ client: ChromeExtension, _ space: String
    ) throws -> Entry {
        guard let page = target.window.visiblePage, let entry = entry(page), entry.space == space,
            entry.window == target.id
        else { throw Refusal(message: "No active web contents to capture") }
        let granted = grants[Copy(id: client.id, space: space)].map { $0.tab == entry.id } ?? false
        // As in Chrome, reading one site isn’t enough, because the page can show others in frames.
        guard granted || client.sites.contains("<all_urls>") else {
            throw Refusal(message: "Either the '<all_urls>' or 'activeTab' permission is required.")
        }
        return entry
    }

    /// Copies the visible page of one window for an extension that may read it.
    ///
    /// - Returns: The finished answer, because a large picture is encoded away from the main actor.
    private func picture(_ values: [Any], _ client: ChromeExtension, _ space: String) async throws -> Data {
        let options = values.first as? [String: Any] ?? [:]
        // Never another window than the one the extension named.
        let target = try window(values.dropFirst().first, space)
        let entry = try capturable(target, client, space)
        let url = entry.url
        let now = ContinuousClock.now
        pictures.removeAll { $0.duration(to: now) > .seconds(1) }
        guard pictures.count < 2 else {
            throw Refusal(
                message: "This request exceeds the MAX_CAPTURE_VISIBLE_TAB_CALLS_PER_SECOND quota.")
        }
        guard let image = entry.picture() else {
            throw Refusal(message: "Failed to capture tab: image readback failed")
        }
        pictures.append(now)
        let png = options["format"] as? String == "png"
        let quality = min(max(options["quality"] as? Int ?? 92, 0), 100)
        guard let reply = await PagePicture.reply(image, png: png, quality: Double(quality) / 100) else {
            throw Refusal(message: "Failed to capture tab: encoding failed")
        }
        // The extension, its access or the page can have changed while the picture was encoded.
        guard let now = find(client.id), windows[target.id]?.window === target.window,
            try capturable(target, now, space) === entry, entry.url == url
        else { throw Refusal(message: "The tab changed while it was captured.") }
        return reply
    }

    private func snapshot(_ client: ChromeExtension, _ space: String) -> [String: Any] {
        let own = tabs.values.filter { $0.space == space }.sorted { $0.id < $1.id }
        let owners = Set(own.map(\.window))
        let current = front(space)?.id
        return [
            "tabs": own.compactMap { describe($0, for: client) },
            "windows": owners.compactMap { id -> [String: Any]? in
                windows[id].map { ["id": $0.number, "focused": id == focused] }
            },
            "current": current.flatMap { windows[$0]?.number } ?? -1,
        ]
    }

    /// A checked place that an extension may open.
    private enum Destination {
        case empty
        case page(String)
        case website(WebAddress)
    }

    private func destination(_ text: String?, _ client: ChromeExtension) throws -> Destination {
        guard let text else { return .empty }
        guard text.utf8.count <= ChromiumMessage.address else { throw Refusal(message: "Invalid url.") }
        if let path = Self.page(text, base: "chrome-extension://\(client.id)/") { return .page(path) }
        guard let address = URL(string: text).flatMap({ WebAddress.submitted($0, clean: false) }) else {
            throw Refusal(message: "Plume doesn’t open this address: \(text.prefix(200))")
        }
        return .website(address)
    }

    private func create(_ values: [Any], _ client: ChromeExtension, _ space: String) throws -> Any? {
        let target = try window(values.dropFirst(2).first, space)
        let selecting = values.dropFirst().first as? Bool ?? true
        return try open([values.first as? String], selecting: selecting, in: target, client).tabs.first
    }

    /// Opens a window that an extension asked for, as tabs of the window in use.
    ///
    /// Plume remembers these tabs, because the extension can later close only them.
    private func createWindow(_ values: [Any], _ client: ChromeExtension, _ space: String) throws -> Any? {
        let texts = (values.first as? [Any])?.map { $0 as? String } ?? [nil]
        let target = try window(nil, space)
        let result = try open(texts, selecting: values.dropFirst().first as? Bool ?? true, in: target, client)
        let copy = Copy(id: client.id, space: space)
        let earlier = (separate[copy]?[target.id] ?? []).filter { target.window.holds(tab: $0) }
        separate[copy, default: [:]][target.id] = earlier + result.opened
        return ["window": windows[target.id]?.number ?? -1, "tabs": result.tabs]
    }

    /// Closes the tabs that an extension opened as a window, and nothing else in the window that holds them.
    private func removeWindow(_ value: Any?, _ client: ChromeExtension, _ space: String) throws {
        let copy = Copy(id: client.id, space: space)
        guard let number = value as? Int, let id = windows.first(where: { $0.value.number == number })?.key,
            let own = separate[copy]?[id], let window = windows[id]?.window
        else { throw Refusal(message: "Plume closes only windows that this extension opened.") }
        separate[copy]?[id] = nil
        for tab in own where window.holds(tab: tab) { window.close(tab: tab) }
    }

    private func open(
        _ texts: [String?], selecting: Bool, in target: (window: any ChromeWindow, id: UUID), _ client: ChromeExtension
    ) throws -> (tabs: [[String: Any]], opened: [UUID]) {
        let now = ContinuousClock.now
        let recent = (opened[client.id] ?? []).filter { $0.duration(to: now) < .seconds(60) }
        guard recent.count + texts.count <= 20 else {
            throw Refusal(message: "This extension opened too many tabs.")
        }
        // All of them are checked first, so a wrong one opens nothing.
        let places = try texts.map { try destination($0, client) }
        let number = windows[target.id]?.number ?? -1
        // The page has no Chromium tab until it loads, so this describes it without a usable number.
        let tabs = texts.enumerated().map { index, text -> [String: Any] in
            let active = selecting && index == 0
            return [
                "id": -1, "index": 0, "windowId": number, "active": active, "highlighted": active, "pinned": false,
                "incognito": false, "status": "loading", "pendingUrl": text ?? "", "mutedInfo": ["muted": false],
            ]
        }
        if let started, started.duration(to: now) < .seconds(15), welcomed.remove(client.id) == nil {
            return (tabs, [])
        }
        var found: [UUID] = []
        for (index, place) in places.enumerated() {
            let selecting = selecting && index == 0
            let tab =
                switch place {
                case .empty: target.window.openTab(nil, selecting: selecting)
                case .page(let path): target.window.openPage(path, of: client)
                case .website(let address): target.window.openTab(address, selecting: selecting)
                }
            guard let tab else { break }
            found.append(tab)
        }
        opened[client.id] = recent + found.map { _ in now }
        guard found.count == places.count else {
            for tab in found { target.window.close(tab: tab) }
            throw Refusal(message: "Plume couldn’t open a tab.")
        }
        return (tabs, found)
    }

    /// Finds a page inside an extension.
    ///
    /// - Parameters:
    ///   - text: A path or a full address from the extension.
    ///   - base: The extension’s own origin, ending in a slash.
    /// - Returns: The path without a leading slash, or nil for any other address.
    static func page(_ text: String, base: String) -> String? {
        guard let origin = URL(string: base),
            let url = URL(string: text, relativeTo: origin)?.absoluteURL.standardized,
            url.absoluteString.hasPrefix(base), url.user() == nil, url.port == nil
        else { return nil }
        let path = String(url.absoluteString.dropFirst(base.count))
        return path.isEmpty ? nil : path
    }

    private func update(_ values: [Any], _ client: ChromeExtension, _ space: String) throws {
        let entry = try tab(values.first, space)
        let properties = values.dropFirst().first as? [String: Any] ?? [:]
        if let text = properties["url"] as? String {
            guard text.utf8.count <= ChromiumMessage.address,
                let address = URL(string: text).flatMap({ WebAddress.submitted($0, clean: false) })
            else { throw Refusal(message: "Plume doesn’t open this address: \(text.prefix(200))") }
            entry.command(.visit(address))
        }
        if properties["active"] as? Bool == true || properties["highlighted"] as? Bool == true, let page = entry.page {
            windows[entry.window]?.window?.show(page)
        }
    }

    private func change(_ name: String, _ value: Any?, _ id: String, _ space: String) {
        let copy = Copy(id: id, space: space)
        let details = value as? [String: Any] ?? [:]
        // Turning a button on or off names the tab directly.
        let tab = details["tabId"] as? Int ?? value as? Int
        var button = tab.flatMap { tabButtons[copy]?[$0] } ?? buttons[copy] ?? Button()
        switch name {
        case "setBadgeText": button.badge = ChromeExtension.text(details["text"], 8) ?? ""
        case "setTitle": button.title = ChromeExtension.text(details["title"], 256)
        case "setPopup":
            let text = details["popup"] as? String ?? ""
            button.popup = text.isEmpty ? "" : Self.page(text, base: "chrome-extension://\(id)/") ?? ""
        case "setIcon":
            // The support script always sends a small PNG. Anything else keeps the last icon.
            button.icon = (details["png"] as? String).flatMap {
                $0.utf8.count <= 65_536 ? Data(base64Encoded: $0) : nil
            }
        case "enable": button.enabled = true
        case "disable": button.enabled = false
        default: return
        }
        if let tab {
            guard tabs[tab]?.space == space else { return }
            tabButtons[copy, default: [:]][tab] = button
        } else {
            buttons[copy] = button
        }
    }

    // The person’s own zoom steps, so the menu, the shortcut and the saved zoom of the site stay in agreement.
    private func zoom(_ entry: Entry, to percent: Int) {
        guard let page = entry.page, let change = page.changeZoom,
            let target = SiteZoom.levels.min(by: { abs($0 - percent) < abs($1 - percent) })
        else { return }
        if target == 100 { return change(0) }
        for _ in SiteZoom.levels where page.zoom != target {
            let before = page.zoom
            change(page.zoom < target ? 1 : -1)
            if page.zoom == before { return }
        }
    }

    private func arrange(_ name: String, _ values: [Any], _ id: String, _ space: String) {
        let copy = Copy(id: id, space: space)
        func key(_ value: Any?) -> String? {
            ((value as? String) ?? (value as? Int).map(String.init)).flatMap { $0.utf8.count <= 512 ? $0 : nil }
        }
        // Every pattern is compared each time a menu opens.
        func patterns(_ value: Any?) -> [String] {
            (value as? [String] ?? []).prefix(256).filter { $0.utf8.count <= 512 }
        }
        var items = menus[copy] ?? []
        switch name {
        case "create":
            guard let details = values.first as? [String: Any], let item = key(details["id"]), items.count < 256,
                !items.contains(where: { $0.id == item })
            else { return }
            let title = ChromeExtension.text(details["title"], 256) ?? ""
            items.append(
                Menu(
                    id: item, parent: key(details["parentId"]), title: title,
                    kind: details["type"] as? String ?? "normal",
                    contexts: Set((details["contexts"] as? [String] ?? ["page"]).prefix(32)),
                    checked: details["checked"] as? Bool ?? false, enabled: details["enabled"] as? Bool ?? true,
                    visible: details["visible"] as? Bool ?? true,
                    documents: patterns(details["documentUrlPatterns"]), number: details["id"] is Int))
        case "update":
            guard let index = items.firstIndex(where: { $0.id == key(values.first) }),
                let details = values.dropFirst().first as? [String: Any]
            else { return }
            if details["title"] is String { items[index].title = ChromeExtension.text(details["title"], 256) ?? "" }
            if let kind = details["type"] as? String { items[index].kind = kind }
            if let contexts = details["contexts"] as? [String] { items[index].contexts = Set(contexts.prefix(32)) }
            if let checked = details["checked"] as? Bool { items[index].checked = checked }
            if let enabled = details["enabled"] as? Bool { items[index].enabled = enabled }
            if let visible = details["visible"] as? Bool { items[index].visible = visible }
            if details["documentUrlPatterns"] != nil {
                items[index].documents = patterns(details["documentUrlPatterns"])
            }
            if let parent = key(details["parentId"]) { items[index].parent = parent }
        case "remove":
            guard let item = key(values.first) else { return }
            items.removeAll { $0.id == item || $0.parent == item }
        case "removeAll": items = []
        default: return
        }
        menus[copy] = items
    }

    private func listen(_ values: [Any], _ id: String) {
        let names = Set((values.dropFirst().first as? [String] ?? []).prefix(64).filter { $0.utf8.count <= 64 })
        guard values.first as? String == "worker" else {
            // A popup or settings page. Its worker must also wake to pass events on.
            pageInterests[id] = names
            return
        }
        guard interests[id] != names else { return }
        let first = interests[id] == nil
        interests[id] = names
        remember(id, names)
        guard first, let client = find(id) else { return }
        // Pages can finish loading while a new extension starts for the first time.
        for entry in tabs.values where entry.url != nil && !entry.loading {
            guard let tab = describe(entry, for: client) else { continue }
            send("tabs.onUpdated", [entry.id, ["status": "complete"], tab], to: id, in: entry.space)
        }
    }

    // MARK: Parts

    // Writes only what changes, because every write draws the buttons again.
    private func forgetButtons(on tab: Int) {
        for (copy, own) in tabButtons where own[tab] != nil { tabButtons[copy]?[tab] = nil }
    }

    private func entry(_ page: PageNavigation) -> Entry? { tabs.values.first { $0.page === page } }

    private func tab(_ value: Any?, _ space: String) throws -> Entry {
        guard let id = value as? Int, let entry = tabs[id], entry.space == space, entry.page != nil else {
            throw Refusal(message: "No tab with id: \(value.map { "\($0)" } ?? "undefined").")
        }
        return entry
    }

    private func front(_ space: String) -> (window: any ChromeWindow, id: UUID)? {
        let own = Set(tabs.values.filter { $0.space == space }.map(\.window))
        let id = latest.flatMap { own.contains($0) ? $0 : nil } ?? own.min { $0.uuidString < $1.uuidString }
        return id.flatMap { id in windows[id]?.window.map { ($0, id) } }
    }

    private func describe(_ entry: Entry, for client: ChromeExtension) -> [String: Any]? {
        guard let page = entry.page, let owner = windows[entry.window], let window = owner.window,
            let place = window.place(of: page)
        else { return nil }
        let active = window.visiblePage === page
        var tab: [String: Any] = [
            "id": entry.id, "index": place.index, "windowId": owner.number, "active": active, "highlighted": active,
            "selected": active, "pinned": place.pinned, "incognito": false, "audible": false, "discarded": false,
            "frozen": false, "autoDiscardable": true, "groupId": -1, "mutedInfo": ["muted": false],
            "status": entry.loading ? "loading" : "complete",
        ]
        let granted = grants[Copy(id: client.id, space: entry.space)].map { $0.tab == entry.id } ?? false
        if let url = entry.url, granted || client.permissions.contains("tabs") || client.reaches(url) {
            tab["url"] = url.absoluteString
            tab["title"] = entry.title
        }
        return tab
    }

    private func sameSite(_ old: URL?, _ new: URL?) -> Bool {
        old != nil && old?.scheme == new?.scheme && old?.host() == new?.host() && old?.port == new?.port
    }

    private func send(_ name: String, in space: String, _ values: (ChromeExtension) -> [Any]?) {
        for id in Set(interests.keys).union(pageInterests.keys) {
            guard interests[id]?.contains(name) == true || pageInterests[id]?.contains(name) == true,
                let client = find(id), let values = values(client)
            else { continue }
            send(name, values, to: id, in: space)
        }
    }

    private func send(_ name: String, _ values: [Any], to id: String, in space: String) {
        guard interests[id]?.contains(name) == true || pageInterests[id]?.contains(name) == true,
            let data = try? JSONSerialization.data(withJSONObject: ["plume": name, "values": values])
        else { return }
        deliver(id, space, data)
    }
}
