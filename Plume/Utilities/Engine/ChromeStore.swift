import AppKit
import Network
import Observation

/// Installs Chrome Web Store extensions into Plume’s Chromium engine.
///
/// Plume never runs a page’s claim that something should be installed. The person starts each installation from
/// Plume’s own controls, reads what the extension can do, and agrees. The package must carry the store’s signature.
/// Chromium loads extensions only when it starts, so a change restarts the engine and reopens its pages.
///
/// A change counts once it is on disk. An extension that the store withdrew is the exception: it stops at once, and
/// a second record keeps it off until the list says so too.
@Observable final class ChromeStore {
    /// The app’s only installer, since the engine is one process.
    static let shared = ChromeStore()

    /// One extension on this Mac.
    nonisolated struct Item: Codable, Equatable, Identifiable, Sendable {
        /// What its verified package declares.
        var details: ChromeExtension
        /// The largest icon in the package, if it has a readable one.
        ///
        /// It isn’t part of the saved list.
        var icon: Data?
        /// Events that wake its worker.
        var events: Set<String> = []
        /// A newer version that Chromium runs from its next start.
        var next: ChromeExtension?
        /// The person’s switches, extra access and keys.
        var choice = ChromeChoice()
        /// Which form of ``ChromeExtension/prepare(_:id:key:script:chromium:)`` made its files.
        var form = ChromeStore.form
        /// Its exact files, from ``ChromeExtension/digest(of:)``.
        ///
        /// Absent for one from before Plume kept this, until the engine has named them once.
        var digest: String?
        /// The files of ``next``.
        var nextDigest: String?
        /// Why the store no longer offers it, which turned it off.
        var withdrawal: Withdrawal?
        /// A newer version that asks for more access and waits for the person’s review.
        var offer: String?
        /// Whether the person removed it and Chromium hasn’t confirmed that yet.
        var removing = false
        var id: String { details.id }
        /// The extension with the access it has now.
        var current: ChromeExtension { details.with(choice) }
    }

    /// Increases when Plume prepares extensions differently, so installed ones are fetched and prepared again.
    nonisolated static let form = 3

    /// What the Chrome Web Store says about an extension it no longer offers.
    nonisolated enum Withdrawal: String, Codable, Sendable {
        /// The store or its developer took it down.
        case removed
        /// The store found that it harms people, so it can’t be turned on again.
        case harmful
    }

    /// What Plume is doing with the extension the person chose.
    enum Phase: Equatable {
        /// Nothing in progress.
        case idle
        /// Receiving the package, in whole percentages.
        case downloading(Int)
        /// Checking signatures and unpacking.
        case checking
        /// Waiting for the person to read its access and agree.
        case review(Item)
        /// Handing the files to Chromium.
        case adding(Item)
        /// The last attempt ended without changing anything.
        case failed(Issue)
    }

    /// Explanations that never include addresses or file names.
    enum Issue: Error {
        /// The store or the route to it didn’t answer.
        case network
        /// The proxy rules of the spaces block this download or don’t agree on its route.
        case policy
        /// The package isn’t what the store signed.
        case signature
        /// The package can’t be read or is too large.
        case damaged
        /// Made for extension rules Chrome itself has dropped.
        case retired
        /// Needs a newer Chromium than Plume carries.
        case newer
        /// Asks for control that Plume keeps for its own protection.
        case conflict
        /// The store offered an older version than the installed one.
        case older
        /// A proxy rule changed while Plume was downloading.
        case changed
        /// The engine takes no more extensions.
        case full
        /// Chromium or this Mac refused the files.
        case storage
    }

    /// Installed extensions, sorted by name.
    private(set) var items: [Item] = []
    /// The current installation, one at a time.
    private(set) var phase = Phase.idle
    /// The store identifier behind ``phase``.
    private(set) var target: String?
    /// Extensions whose change waits for Chromium to restart.
    ///
    /// Their switches stay disabled meanwhile.
    private(set) var changing: Set<String> = []
    /// Enabled extensions that Chromium didn’t load.
    private(set) var missing: Set<String> = []
    /// Optional access that waits for the person’s decision over the front window.
    private(set) var question: ChromeTabs.Request?
    /// Extensions that the store withdrew and the person hasn’t heard about yet.
    private(set) var withdrawn: [Item] = []
    /// Whether the proxy rules of the spaces keep Plume from looking for newer versions.
    private(set) var paused = false
    /// Whether the saved list can’t be read.
    ///
    /// Nothing runs and nothing replaces it until the person starts again.
    private(set) var unreadable = false
    /// Extensions that stopped at once, while the list on disk may still call them on.
    private(set) var revoked: [String: Withdrawal] = [:]
    /// Whether an update waits for the next start of Chromium.
    var waiting: Bool { items.contains { $0.next != nil } }

    /// What the installer asks of the network and the engine.
    ///
    /// Tests supply offline answers.
    struct Source {
        /// Where the time of the last check and urgent refusals are kept.
        var defaults = UserDefaults.standard
        /// Asks which versions are current, through a permitted route.
        var check:
            @Sendable ([(id: String, version: String)], [ProxyConfiguration]) async throws
                -> [String: ChromeUpdates.Verdict] = { try await ChromeStore.check($0, route: $1) }
        /// Downloads and prepares one package, through a permitted route.
        var fetch: @Sendable (String, [ProxyConfiguration], @Sendable (Int) async -> Void) async throws -> Ready = {
            try await ChromeStore.fetch($0, route: $1, progress: $2)
        }
        /// Hands prepared files to the engine.
        var install: (String, URL) async -> Bool = { await ChromiumEngine.shared.install($0, folder: $1) }
        /// Asks the engine to erase an extension.
        var uninstall: (String) async -> Bool = { await ChromiumEngine.shared.uninstall($0) }
        /// Tells open profiles about a choice.
        var choose: (String, ChromeChoice) async -> Void = { await ChromiumEngine.shared.choose($0, $1) }
        /// Restarts a running engine.
        var restart: () -> Void = { ChromiumEngine.shared.restart() }
        /// Restarts a running engine and waits until the old one has ended.
        var restartAndWait: () async -> Void = { await ChromiumEngine.shared.restartAndWait() }
    }

    /// The check in progress.
    ///
    /// Tests wait for it.
    @ObservationIgnored private(set) var refresh: Task<Void, Never>?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var writing: Task<Result<Void, Refusal>, Never>?
    @ObservationIgnored private var saved: [Item]?
    @ObservationIgnored private var next = Date.distantPast
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var workspace: URL?
    @ObservationIgnored private var added: String?
    @ObservationIgnored private var decision: CheckedContinuation<Bool, Never>?
    private let disk: ChromeStoreDisk
    private let tabs: ChromeTabs
    private let source: Source
    private static let checkedKey = "chromeStore.checked"
    private static let revokedKey = "chromeStore.revoked"

    /// The hosts that serve packages.
    nonisolated static let hosts = ["clients2.google.com", "clients2.googleusercontent.com"]

    /// Reads the installed list without starting Chromium.
    ///
    /// - Parameters:
    ///   - folder: Where Plume keeps names, icons and access. Tests supply their own.
    ///   - tabs: What extensions ask about pages. Tests supply their own, so they never answer for the app.
    ///   - source: The store and the engine. Tests supply offline ones.
    init(
        folder: URL = .applicationSupportDirectory.appending(path: "Chrome Extensions", directoryHint: .isDirectory),
        tabs: ChromeTabs = .shared, source: Source = Source()
    ) {
        disk = ChromeStoreDisk(folder: folder)
        self.tabs = tabs
        self.source = source
        switch disk.read() {
        case .list(let list):
            items = list
            saved = list
        case .unreadable: unreadable = true
        }
        for item in items { tabs.restore(item.id, events: item.events) }
        tabs.decide = { [weak self] request in await self?.ask(request) ?? false }
        tabs.find = { [weak self] id in self?.items.first { $0.id == id && $0.choice.enabled }?.current }
        tabs.keys = { [weak self] id in self?.items.first { $0.id == id }.map { self?.keys(of: $0) ?? [:] } ?? [:] }
        tabs.remember = { [weak self] id, events in
            self?.edit { Self.change(id, in: &$0) { $0.events = events } }
        }
        // The last run may have ended before the list on disk knew about these.
        let refused = source.defaults.dictionary(forKey: Self.revokedKey) as? [String: String] ?? [:]
        if !refused.isEmpty { stop(refused.mapValues { Withdrawal(rawValue: $0) ?? .harmful }) }
        let old = items.filter { $0.icon != nil }
        if !items.isEmpty { Task { await loadIcons(moving: old) } }
        if !revoked.isEmpty { Task { await retry() } }
    }

    // A list from before icons had their own files gives them up once those files exist.
    private func loadIcons(moving old: [Item]) async {
        for item in old { await disk.keep(item.icon, for: item.id) }
        if !old.isEmpty {
            saved = nil
            edit { _ in }
        }
        let icons = await disk.icons(for: items.map(\.id))
        for index in items.indices where items[index].icon == nil { items[index].icon = icons[items[index].id] }
    }

    /// Puts a list that can’t be read aside and starts with an empty one.
    ///
    /// Call this only for the person’s own decision. The file stays in Plume’s folder.
    ///
    /// - Returns: False when the file couldn’t be moved, which changes nothing.
    func startOver() async -> Bool {
        guard unreadable, (try? await disk.setAside()) != nil else { return false }
        saved = []
        unreadable = false
        return true
    }

    // MARK: Adding

    /// Finds the extension a store page describes.
    ///
    /// - Parameter url: The address of the visible page.
    /// - Returns: The store identifier, or nil for any other page.
    nonisolated static func identifier(on url: URL) -> String? {
        guard BoundedDownload.plain(url) else { return nil }
        let parts = url.pathComponents.dropFirst()
        let path: ArraySlice<String>
        switch url.host() {
        case "chromewebstore.google.com": path = parts
        case "chrome.google.com" where parts.first == "webstore": path = parts.dropFirst()
        default: return nil
        }
        // Either /detail/name/identifier or /detail/identifier, sometimes followed by a section name.
        guard path.first == "detail" else { return nil }
        return path.dropFirst().prefix(2).first(where: ChromePackage.isIdentifier)
    }

    /// Downloads and checks an extension, then waits for the person’s agreement.
    ///
    /// - Parameters:
    ///   - id: The store identifier.
    ///   - proxy: Decides whether and how Plume may reach the store.
    func request(_ id: String, proxy: ProxyController?) {
        guard ChromePackage.isIdentifier(id), job == nil else { return }
        clean()
        target = id
        phase = .downloading(0)
        guard !unreadable else { return phase = .failed(.storage) }
        // The extension runs in every space, so its download follows the rules of all of them.
        guard let route = Self.route(proxy) else {
            phase = .failed(.policy)
            return
        }
        let token = proxy?.addObserver { [weak self] in self?.interrupt() }
        job = Task { [weak self, source] in
            defer { if let token { proxy?.removeObserver(token) } }
            do {
                let ready = try await source.fetch(id, route) { percent in
                    await MainActor.run {
                        guard !Task.isCancelled, self?.job != nil else { return }
                        self?.phase = percent < 100 ? .downloading(percent) : .checking
                    }
                }
                guard let self, !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: ready.workspace)
                    return
                }
                workspace = ready.workspace
                if let installed = items.first(where: { $0.id == id })?.details.version,
                    Self.isVersion(installed, newerThan: ready.item.details.version)
                {
                    clean()
                    throw Issue.older
                }
                phase = .review(ready.item)
            } catch {
                guard let self, !Task.isCancelled else { return }
                phase = .failed(Self.issue(error))
            }
            self?.job = nil
        }
    }

    // What arrives over a route that no longer counts is never used.
    private func interrupt() {
        switch phase {
        case .downloading, .checking:
            job?.cancel()
            job = nil
            clean()
            phase = .failed(.changed)
        case .idle, .review, .adding, .failed: return
        }
    }

    private static func route(_ proxy: ProxyController?) -> [ProxyConfiguration]? {
        proxy.map { $0.updateRoute(hosts: hosts, everySpace: true) } ?? []
    }

    /// Adds the reviewed extension, or the reviewed version of an installed one, and restarts Chromium.
    func add() {
        // One change at a time, or an older choice could be written over a switch that is just turning off.
        guard case .review(let item) = phase, let workspace, job == nil, !changing.contains(item.id) else { return }
        phase = .adding(item)
        changing.insert(item.id)
        job = Task {
            defer { changing.remove(item.id) }
            do {
                let isNew = !items.contains { $0.id == item.id && $0.choice.enabled }
                guard !isNew || items.count(where: \.choice.enabled) < ChromeApproval.limit else { throw Refusal.full }
                guard await source.install(item.id, Self.files(workspace)) else { throw Refusal.storage }
                // Chromium runs only the files in this list, so an unsaved one would never start.
                try await commit { [self] in adopt(item, in: &$0) }
                guard items.contains(where: { $0.id == item.id && $0.choice.enabled }) else {
                    throw Refusal.unavailable
                }
                await disk.keep(item.icon, for: item.id)
                phase = .idle
                target = nil
                added = item.id
                source.restart()
            } catch {
                phase = .failed(error as? Refusal == .full ? .full : .storage)
            }
            clean()
            job = nil
        }
    }

    // An installed extension keeps running its approved files until Chromium has started with the new ones.
    private func adopt(_ item: Item, in list: inout [Item]) {
        guard let index = list.firstIndex(where: { $0.id == item.id }) else {
            var item = item
            // A new one starts without any extra access.
            item.choice = ChromeChoice()
            list.append(item)
            list.sort { $0.details.name.localizedStandardCompare($1.details.name) == .orderedAscending }
            return
        }
        guard list[index].withdrawal != .harmful, revoked[item.id] == nil, !list[index].removing else { return }
        list[index].next = item.details
        list[index].nextDigest = item.digest
        list[index].form = item.form
        list[index].icon = item.icon ?? list[index].icon
        list[index].offer = nil
        list[index].withdrawal = nil
        // Accepting more access for an installed extension keeps its switches.
        list[index].choice.enabled = true
    }

    /// Stops the current installation and deletes what it downloaded.
    func cancel() {
        if case .adding = phase { return }
        job?.cancel()
        job = nil
        clean()
        phase = .idle
        target = nil
    }

    /// Removes an extension with everything it saved, and restarts Chromium.
    ///
    /// The wish is on disk before anything is deleted. If Chromium doesn’t confirm it, the extension stays off and in
    /// the list as ``Item/removing``, and the next start of Chromium tries again.
    ///
    /// - Parameter id: The installed extension.
    /// - Returns: False when the removal isn’t complete.
    func remove(_ id: String) async -> Bool {
        // A switch that is still being saved could otherwise come back after the removal.
        guard items.contains(where: { $0.id == id }), !changing.contains(id) else { return false }
        changing.insert(id)
        defer { changing.remove(id) }
        do {
            try await commit {
                Self.change(id, in: &$0) {
                    $0.removing = true
                    $0.choice.enabled = false
                }
            }
        } catch {
            return false
        }
        tabs.silence(id)
        let done = await finishRemoval(id)
        source.restart()
        return done
    }

    // The engine keeps its own record from here on, and erases the files and data before it starts Chromium.
    private func finishRemoval(_ id: String) async -> Bool {
        guard await source.uninstall(id) else { return false }
        do {
            try await commit { $0.removeAll { $0.id == id } }
        } catch {
            return false
        }
        withdrawn.removeAll { $0.id == id }
        revoked[id] = nil
        source.defaults.set(revoked.mapValues(\.rawValue), forKey: Self.revokedKey)
        await disk.keep(nil, for: id)
        tabs.remove(id)
        return true
    }

    // MARK: Switches

    /// Why a switch didn’t move.
    enum Refusal: Error {
        /// The extension is gone, or never asked for this.
        case unavailable
        /// Chromium didn’t confirm the change, so nothing changed.
        case storage
        /// The engine takes no more extensions.
        case full
    }

    /// Turns an extension on or off without deleting anything it saved.
    ///
    /// - Parameters:
    ///   - id: The installed extension.
    ///   - enabled: Whether Chromium loads it.
    /// - Throws: ``Refusal`` when nothing changed, including for an extension that the store found harmful.
    func setEnabled(_ id: String, _ enabled: Bool) async throws {
        if enabled {
            guard let item = items.first(where: { $0.id == id }), item.withdrawal != .harmful, !item.removing,
                revoked[id] == nil
            else { throw Refusal.unavailable }
            guard item.choice.enabled || items.count(where: \.choice.enabled) < ChromeApproval.limit else {
                throw Refusal.full
            }
        }
        try await change(id) { $0.enabled = enabled }
    }

    /// Lets an extension run scripts that no store reviewed, or stops it.
    ///
    /// Call this only for the person’s own confirmed choice in Plume. Chromium restarts either way, so a script that
    /// is no longer allowed also stops in pages that are already open.
    ///
    /// - Parameters:
    ///   - id: The installed extension.
    ///   - allowed: Whether the person agreed.
    /// - Throws: ``Refusal`` when nothing changed, including for an extension that never asked for this.
    func setUserScripts(_ id: String, _ allowed: Bool) async throws {
        guard !allowed || items.contains(where: { $0.id == id && $0.details.wantsUserScripts }) else {
            throw Refusal.unavailable
        }
        try await change(id) { $0.userScripts = allowed }
    }

    /// Adds or takes back optional access.
    ///
    /// - Parameters:
    ///   - id: The installed extension.
    ///   - permissions: All optional permissions it has from now on.
    ///   - origins: All optional sites it has from now on.
    /// - Throws: ``Refusal`` when nothing changed, including for access its developer never declared.
    func setAccess(_ id: String, permissions: [String], origins: [String]) async throws {
        guard let details = items.first(where: { $0.id == id })?.details,
            Set(permissions).isSubset(of: details.optionalPermissions), origins.count <= 256,
            origins.allSatisfy({ origin in
                details.optionalSites.contains { ChromeExtension.pattern(origin, isWithin: $0) }
            })
        else { throw Refusal.unavailable }
        try await change(id) {
            $0.permissions = permissions
            // The engine takes ordinary websites only, which is what this means for one.
            $0.origins = origins.map { $0 == "<all_urls>" ? "*://*/*" : $0 }
        }
    }

    /// Shows a question about optional access, and applies the answer.
    ///
    /// - Parameter request: Access that ``ChromeTabs`` compared with the developer’s declaration.
    /// - Returns: Whether the person agreed and Chromium saved it. Silence counts as a refusal.
    private func ask(_ request: ChromeTabs.Request) async -> Bool {
        guard question == nil, decision == nil, phase == .idle, changing.isEmpty else { return false }
        ChromePopup.shared.close()
        let silence = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            self?.answer(request, false)
        }
        defer { silence.cancel() }
        let agreed = await withCheckedContinuation {
            decision = $0
            question = request
        }
        guard agreed, let choice = items.first(where: { $0.id == request.id })?.choice else { return false }
        do {
            try await setAccess(
                request.id, permissions: choice.permissions + request.permissions,
                origins: choice.origins + request.origins)
            return true
        } catch {
            return false
        }
    }

    /// Receives the person’s decision about a question.
    ///
    /// - Parameters:
    ///   - request: The question on screen.
    ///   - agreed: Whether they allowed the access.
    func answer(_ request: ChromeTabs.Request, _ agreed: Bool) {
        guard question == request else { return }
        question = nil
        decision?.resume(returning: agreed)
        decision = nil
    }

    /// Keeps an extension’s button beside the puzzle piece, or only inside its menu.
    ///
    /// - Parameters:
    ///   - id: The installed extension.
    ///   - pinned: Whether the button stays visible.
    func setPinned(_ id: String, _ pinned: Bool) {
        edit { Self.change(id, in: &$0) { $0.choice.pinned = pinned } }
    }

    /// One command of one extension.
    struct KeyOwner: Equatable {
        /// The extension’s identifier.
        let id: String
        /// The command’s name.
        let command: String
    }

    /// The keys of every enabled extension, each with the one command it runs.
    ///
    /// Settings and pages both read this, so they never disagree. Keys that the person chose come before a developer’s
    /// suggestion. Between two of the same kind, the extension that comes first in the list has them.
    ///
    /// - Parameter extra: An extension to include even while it is off.
    /// - Returns: Commands by their keys. The browser’s own keys are compared later, because menus change.
    func keyOwners(including extra: String? = nil) -> [ChromeShortcut: KeyOwner] {
        var owners: [ChromeShortcut: KeyOwner] = [:]
        let active = items.filter { $0.choice.enabled || $0.id == extra }
        for item in active {
            for command in item.details.commands {
                guard let keys = item.choice.shortcuts[command.id].flatMap({ ChromeShortcut($0) }) else { continue }
                if owners[keys] == nil { owners[keys] = KeyOwner(id: item.id, command: command.id) }
            }
        }
        for item in active {
            for command in item.details.commands where item.choice.shortcuts[command.id] == nil {
                guard let keys = command.keys.flatMap({ ChromeShortcut($0) }) else { continue }
                if owners[keys] == nil { owners[keys] = KeyOwner(id: item.id, command: command.id) }
            }
        }
        return owners
    }

    /// The keys that run each command of an extension now.
    ///
    /// - Parameter item: The installed extension.
    /// - Returns: Keys by command. A command without keys, or whose keys something else uses, is absent.
    func keys(of item: Item) -> [String: ChromeShortcut] {
        var result: [String: ChromeShortcut] = [:]
        for (keys, owner) in keyOwners(including: item.id)
        where owner.id == item.id && !keys.isTaken(in: NSApplication.shared.mainMenu) {
            result[owner.command] = keys
        }
        return result
    }

    /// Changes the keys of one command.
    ///
    /// - Parameters:
    ///   - keys: The new keys, or nil for none.
    ///   - command: The command’s name.
    ///   - id: The installed extension.
    /// - Returns: False when Plume, a menu or another command already uses these keys.
    func setKeys(_ keys: ChromeShortcut?, for command: String, of id: String) -> Bool {
        guard let item = items.first(where: { $0.id == id }),
            item.details.commands.contains(where: { $0.id == command })
        else { return false }
        if let keys {
            let owner = keyOwners()[keys]
            guard owner == nil || owner == KeyOwner(id: id, command: command),
                !keys.isTaken(in: NSApplication.shared.mainMenu)
            else { return false }
        }
        edit { Self.change(id, in: &$0) { $0.choice.shortcuts[command] = keys?.text ?? "" } }
        return true
    }

    // Chromium starts only with what this list says, so the change is safe once the list is on disk.
    private func change(_ id: String, _ edit: @escaping (inout ChromeChoice) -> Void) async throws {
        guard let item = items.first(where: { $0.id == id }), !changing.contains(id) else { throw Refusal.unavailable }
        var choice = item.choice
        edit(&choice)
        guard choice != item.choice else { return }
        changing.insert(id)
        defer { changing.remove(id) }
        try await commit { [self] in
            // The store may have withdrawn it while the list was being written.
            guard revoked[id] == nil || !choice.enabled else { return }
            Self.change(id, in: &$0) { edit(&$0.choice) }
        }
        guard let now = items.first(where: { $0.id == id })?.choice, now.order == choice.order else {
            throw Refusal.unavailable
        }
        if !choice.enabled { tabs.silence(id) }
        // Open profiles hear it now, and the next start brings it to every one.
        await source.choose(id, choice)
        await source.restartAndWait()
    }

    /// The extensions Chromium may load, with their exact files and the person’s choices.
    ///
    /// The engine asks for this before Chromium starts and loads nothing else, whatever its folders hold.
    var approvals: [ChromeApproval] {
        items.filter { $0.choice.enabled && !$0.removing && $0.withdrawal != .harmful && revoked[$0.id] == nil }
            .map(ChromeApproval.init)
    }

    // MARK: Updating

    /// Looks for newer versions, at most once a day, when the person opens Chromium or the extension list.
    ///
    /// A version that asks for no further access waits for the next start of Chromium, without interrupting pages.
    /// One that wants more stays unchanged until the person adds it again and agrees.
    ///
    /// - Parameters:
    ///   - proxy: Decides whether and how Plume may reach the store.
    ///   - now: The current time.
    func update(proxy: ProxyController?, now: Date = .now) {
        // An unsaved refusal needs no network.
        if !revoked.isEmpty { Task { await retry() } }
        let last = source.defaults.object(forKey: Self.checkedKey) as? Date
        // A clock set back must not stop checks until it catches up.
        let recent = last.map { abs(now.timeIntervalSince($0)) < 86_400 } ?? false
        let outdated = items.contains { $0.form < Self.form }
        guard refresh == nil, job == nil, !items.isEmpty, !recent || outdated, now >= next else { return }
        paused = Self.route(proxy) == nil
        guard !paused else { return }
        // Ten minutes, then twice as long after each failure, up to a day.
        next = now.addingTimeInterval(min(600 * pow(2, Double(failures)), 86_400))
        failures += 1
        let revision = proxy?.revision
        let token = proxy?.addObserver { [weak self] in self?.refresh?.cancel() }
        refresh = Task {
            defer { refresh = nil }
            defer { if let token { proxy?.removeObserver(token) } }
            let complete = await check(proxy)
            // Another route may be allowed at once.
            guard !Task.isCancelled, proxy?.revision == revision else {
                failures = 0
                return next = .distantPast
            }
            guard complete else { return }
            source.defaults.set(now, forKey: Self.checkedKey)
            // Files from an earlier form are fetched again soon, less often each time.
            if !items.contains(where: { $0.form < Self.form }) { failures = 0 }
        }
    }

    // One lookup and the downloads that follow from it.
    private func check(_ proxy: ProxyController?) async -> Bool {
        let current = items
        // Files from an earlier form are fetched again even when the store has nothing newer.
        let versions = current.map { ($0.id, $0.form < Self.form ? "0" : ($0.next ?? $0.details).version) }
        guard let route = Self.route(proxy), let answer = try? await source.check(versions, route),
            !Task.isCancelled
        else { return false }
        var standing: [String: Withdrawal?] = [:]
        var complete = true
        for item in current {
            switch answer[item.id] {
            case .withdrawn(let reason): standing.updateValue(reason, forKey: item.id)
            case .current, .offered: standing.updateValue(nil, forKey: item.id)
            // Silence and errors change nothing, and the store is asked again.
            case .failed, nil: complete = false
            }
        }
        if await !withdraw(standing) { complete = false }
        for (id, installed) in versions {
            guard case .offered(let version) = answer[id], Self.isVersion(version, newerThan: installed),
                items.first(where: { $0.id == id })?.offer != version
            else { continue }
            // The rules may have changed since the last request, so each one asks for its own route.
            guard !Task.isCancelled, let route = Self.route(proxy) else { return false }
            guard let ready = try? await source.fetch(id, route, { _ in }) else {
                complete = false
                continue
            }
            if !Task.isCancelled, await !stage(ready) { complete = false }
            await disk.discard(ready.workspace)
        }
        return complete
    }

    // Keeps a newer version for the next start. Nobody can remove or switch the extension meanwhile, because files that
    // arrive during a removal would bring it back.
    private func stage(_ ready: Ready) async -> Bool {
        let id = ready.item.id
        guard let digest = ready.item.digest, !changing.contains(id), job == nil,
            let earlier = items.first(where: { $0.id == id }), !earlier.removing
        else { return false }
        guard !Self.isVersion((earlier.next ?? earlier.details).version, newerThan: ready.item.details.version) else {
            return true
        }
        changing.insert(id)
        defer { changing.remove(id) }
        do {
            guard !ready.item.details.wantsMore(than: earlier.details) else {
                try await commit { Self.change(id, in: &$0) { $0.offer = ready.item.details.version } }
                return true
            }
            // Listed first, so a crash in between leaves files that Chromium may load.
            try await commit {
                Self.change(id, in: &$0) {
                    $0.next = ready.item.details
                    $0.nextDigest = digest
                }
            }
            // Chromium may start and the list may change while the files are copied, so both ends name these files.
            guard await source.install(id, Self.files(ready.workspace)) else {
                try await commit {
                    Self.change(id, in: &$0) {
                        guard $0.nextDigest == digest else { return }
                        $0.next = earlier.next
                        $0.nextDigest = earlier.nextDigest
                    }
                }
                return false
            }
            try await commit {
                Self.change(id, in: &$0) {
                    guard $0.nextDigest == digest || $0.digest == digest else { return }
                    $0.form = Self.form
                    $0.offer = nil
                    $0.icon = ready.item.icon ?? $0.icon
                }
            }
            if let icon = ready.item.icon { await disk.keep(icon, for: id) }
            return true
        } catch {
            return false
        }
    }

    /// Turns off extensions that the store withdrew, and keeps what they saved.
    ///
    /// They stop at once, even when this Mac can’t save that. The person hears about each one once. An extension that
    /// was only taken down can be turned on again.
    ///
    /// - Parameter standing: What the store said, with nil for an extension it still offers.
    /// - Returns: Whether the list on disk agrees.
    @discardableResult func withdraw(_ standing: [String: Withdrawal?]) async -> Bool {
        var refused: [String: Withdrawal] = [:]
        var cleared: Set<String> = []
        for item in items {
            guard let said = standing[item.id], said != item.withdrawal,
                // A harmful extension that later disappears from the store is still harmful.
                !(item.withdrawal == .harmful && said == .removed)
            else { continue }
            if let said { refused[item.id] = said } else { cleared.insert(item.id) }
        }
        guard !refused.isEmpty || !cleared.isEmpty else { return revoked.isEmpty }
        let running = items.contains { $0.choice.enabled && refused[$0.id] != nil }
        stop(refused)
        edit { for id in cleared { Self.change(id, in: &$0) { $0.withdrawal = nil } } }
        let done = await retry()
        if running { await source.restartAndWait() }
        return done
    }

    // The preferences remember this apart from the list, so a list that can’t be written never brings one back.
    private func stop(_ refused: [String: Withdrawal]) {
        for index in items.indices {
            guard let reason = refused[items[index].id] else { continue }
            revoked[items[index].id] = reason
            items[index].withdrawal = reason
            guard items[index].choice.enabled else { continue }
            items[index].choice.enabled = false
            tabs.silence(items[index].id)
            withdrawn.append(items[index])
        }
        source.defaults.set(revoked.mapValues(\.rawValue), forKey: Self.revokedKey)
    }

    /// Saves refusals that the list on disk doesn’t hold yet.
    ///
    /// - Returns: Whether it holds all of them now.
    @discardableResult func retry() async -> Bool {
        do { try await commit { _ in } } catch { return false }
        return revoked.isEmpty
    }

    /// Notes that the person has read which extensions the store withdrew.
    func acknowledgeWithdrawal() { withdrawn = [] }

    /// Records what Chromium really loaded, including any waiting version.
    ///
    /// - Parameters:
    ///   - running: The digest of each extension’s files, or nil when the engine didn’t say.
    ///   - scripting: Those that may run scripts no store reviewed.
    func engineStarted(running: [String: String]?, scripting: Set<String>) {
        tabs.engineStarted(added: added)
        added = nil
        guard let running else { return }
        missing = Set(items.filter { $0.choice.enabled && running[$0.id] == nil }.map(\.id))
        edit { list in
            for index in list.indices {
                guard let digest = running[list[index].id] else { continue }
                if let next = list[index].next, list[index].nextDigest == nil || digest == list[index].nextDigest {
                    list[index].details = next
                    list[index].next = nil
                    list[index].nextDigest = nil
                }
                // The engine loads only files from this list, or accepts an extension from before the list once.
                list[index].digest = digest
                // Access that this version no longer declares ends with the version that did.
                list[index].choice = list[index].details.keeping(list[index].choice)
                if !scripting.contains(list[index].id) { list[index].choice.userScripts = false }
            }
        }
        // A removal that an earlier run couldn’t finish.
        for item in items where item.removing && !changing.contains(item.id) {
            changing.insert(item.id)
            Task {
                defer { changing.remove(item.id) }
                _ = await finishRemoval(item.id)
            }
        }
    }

    // MARK: Parts

    /// A verified package that waits for a decision.
    nonisolated struct Ready: Sendable {
        /// What it declares, with the digest of its files.
        let item: Item
        /// The temporary folder that holds its files.
        let workspace: URL
    }

    private static func files(_ workspace: URL) -> URL {
        workspace.appending(path: "Files", directoryHint: .isDirectory)
    }

    private static func issue(_ error: any Error) -> Issue {
        switch error {
        case let issue as Issue: issue
        case ChromePackage.Failure.malformed: .damaged
        case is ChromePackage.Failure: .signature
        case ChromeExtension.Failure.retired: .retired
        case ChromeExtension.Failure.newer: .newer
        case ChromeExtension.Failure.conflict: .conflict
        case is ChromeExtension.Failure, is ChromeArchive.Failure: .damaged
        case is URLError: .network
        default: .storage
        }
    }

    private static func change(_ id: String, in list: inout [Item], _ edit: (inout Item) -> Void) {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        edit(&list[index])
    }

    /// Saves a change to the list and then makes it.
    ///
    /// Changes happen one after another. Each finds its extension by name again, because others can come and go while
    /// the disk is busy.
    ///
    /// - Parameter edit: The change. It runs on the list to save and, once that is on disk, on the current one.
    /// - Throws: ``Refusal`` when it isn’t on disk, which leaves everything as it was.
    private func commit(_ edit: @escaping (inout [Item]) -> Void) async throws(Refusal) {
        let earlier = writing
        let write = Task { () -> Result<Void, Refusal> in
            _ = await earlier?.value
            guard !unreadable else { return .failure(.storage) }
            var list = items
            edit(&list)
            let settled = revoked
            if saved != list {
                do { try await disk.save(list) } catch { return .failure(error as? Refusal ?? .storage) }
                saved = list
            }
            edit(&items)
            // The list on disk refuses these now.
            if !settled.isEmpty {
                for (id, reason) in settled where revoked[id] == reason { revoked[id] = nil }
                source.defaults.set(revoked.mapValues(\.rawValue), forKey: Self.revokedKey)
            }
            return .success(())
        }
        writing = write
        try await write.value.get()
    }

    // For what the person sees at once and nothing depends on. A failure costs only this change at the next launch.
    private func edit(_ change: @escaping (inout [Item]) -> Void) {
        change(&items)
        Task { try? await commit { _ in } }
    }

    private func clean() {
        if let workspace { Task { await disk.discard(workspace) } }
        workspace = nil
    }

    private nonisolated static func allowed(_ url: URL) -> Bool {
        BoundedDownload.plain(url) && url.host().map(hosts.contains) == true
    }

    /// The Chromium version in this copy of Plume, which the store uses to choose a package.
    nonisolated static let chromium: String? = {
        struct Runtime: Decodable {
            struct CEF: Decodable { let version: String }
            let cef: CEF
        }
        let file = Bundle.main.bundleURL.appending(
            path:
                "Contents/XPCServices/PlumeEngine.xpc/Contents/Helpers/Plume Engine.app/Contents/Resources/Runtime.json"
        )
        guard let data = try? Data(contentsOf: file), data.count <= 65536,
            let version = try? JSONDecoder().decode(Runtime.self, from: data).cef.version
        else { return nil }
        return version.firstMatch(of: /chromium-(\d+\.\d+\.\d+\.\d+)$/).map { String($0.1) }
    }()

    /// Builds the store’s request, which names only extensions and the Chromium version.
    ///
    /// - Parameters:
    ///   - extensions: Identifiers with their installed versions, or no version for a new installation.
    ///   - chromium: The engine’s full version.
    ///   - checking: Whether to ask only which versions are current.
    /// - Returns: The address, or nil for anything that isn’t an identifier.
    nonisolated static func address(
        _ extensions: [(id: String, version: String?)], chromium: String, checking: Bool
    ) -> URL? {
        guard !extensions.isEmpty, extensions.allSatisfy({ ChromePackage.isIdentifier($0.id) }) else { return nil }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = hosts[0]
        parts.path = "/service/update2/crx"
        parts.percentEncodedQueryItems =
            [
                URLQueryItem(name: "response", value: checking ? "updatecheck" : "redirect"),
                URLQueryItem(name: "os", value: "mac"), URLQueryItem(name: "arch", value: "arm64"),
                URLQueryItem(name: "prod", value: "chromiumcrx"),
                URLQueryItem(name: "prodversion", value: chromium),
                URLQueryItem(name: "acceptformat", value: "crx3"),
            ]
            + extensions.map { item in
                let version = item.version?.filter { $0.isASCII && ($0.isNumber || $0 == ".") }
                return URLQueryItem(name: "x", value: "id%3D\(item.id)\(version.map { "%26v%3D\($0)" } ?? "")%26uc")
            }
        return parts.url
    }

    /// Compares two version numbers part by part.
    ///
    /// - Parameters:
    ///   - version: The version in question.
    ///   - other: The one it has to exceed.
    /// - Returns: False for equal versions.
    nonisolated static func isVersion(_ version: String, newerThan other: String) -> Bool {
        version.compare(other, options: .numeric) == .orderedDescending
    }

    @concurrent private nonisolated static func check(
        _ current: [(id: String, version: String)], route: [ProxyConfiguration]
    ) async throws -> [String: ChromeUpdates.Verdict] {
        guard let chromium,
            let url = address(current.map { ($0.id, $0.version) }, chromium: chromium, checking: true)
        else { throw Issue.network }
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try await BoundedDownload.fetch(
            url, to: file, limit: ChromeUpdates.limit, configuration: BoundedDownload.configuration(route),
            allowed: allowed
        ) { _ in }
        return ChromeUpdates.read(try Data(contentsOf: file), for: current.map(\.id))
    }

    @concurrent private nonisolated static func fetch(
        _ id: String, route: [ProxyConfiguration], progress: @Sendable (Int) async -> Void
    ) async throws -> Ready {
        guard let chromium, let major = chromium.split(separator: ".").first.flatMap({ Int($0) }),
            let url = address([(id, nil)], chromium: chromium, checking: false),
            let script = Bundle.main.url(forResource: "plume-support", withExtension: "js")
        else { throw Issue.storage }
        let workspace = URL.temporaryDirectory.appending(
            path: "PlumeExtension-" + UUID().uuidString, directoryHint: .isDirectory)
        do {
            let files = workspace.appending(path: "Files", directoryHint: .isDirectory)
            // The engine accepts only a folder that no other account can open.
            try FileManager.default.createDirectory(
                at: files, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = workspace.appending(path: "Package")
            try await BoundedDownload.fetch(
                url, to: file, limit: ChromePackage.limit, configuration: BoundedDownload.configuration(route),
                allowed: allowed, progress: progress)
            await progress(100)
            let package = try ChromePackage(Data(contentsOf: file, options: .mappedIfSafe), expected: id)
            try Task.checkCancellation()
            try ChromeArchive(package.archive).extract(to: files)
            try Task.checkCancellation()
            let details = try ChromeExtension.prepare(
                files, id: id, key: package.key, script: Data(contentsOf: script), chromium: major)
            try FileManager.default.removeItem(at: file)
            var icon: Data?
            if let path = details.icon, let data = try? Data(contentsOf: files.appending(path: path)),
                data.count <= ChromeStoreDisk.iconLimit
            {
                icon = data
            }
            var item = Item(details: details, icon: icon)
            item.digest = try ChromeExtension.digest(of: files)
            return Ready(item: item, workspace: workspace)
        } catch {
            try? FileManager.default.removeItem(at: workspace)
            throw error
        }
    }
}

nonisolated extension ChromeStore.Item {
    private enum CodingKeys: String, CodingKey {
        case details, icon, events, next, choice, form, digest, nextDigest, withdrawal, offer, removing
    }

    /// Writes everything except the icon, which has a file of its own.
    ///
    /// - Parameter encoder: The list being saved.
    /// - Throws: An encoding error.
    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(details, forKey: .details)
        try values.encode(events, forKey: .events)
        try values.encodeIfPresent(next, forKey: .next)
        try values.encode(choice, forKey: .choice)
        try values.encode(form, forKey: .form)
        try values.encodeIfPresent(digest, forKey: .digest)
        try values.encodeIfPresent(nextDigest, forKey: .nextDigest)
        try values.encodeIfPresent(withdrawal, forKey: .withdrawal)
        try values.encodeIfPresent(offer, forKey: .offer)
        if removing { try values.encode(true, forKey: .removing) }
    }

    /// Reads a saved extension, including one from before Plume had switches.
    ///
    /// - Parameter decoder: The saved list.
    /// - Throws: When the extension itself can’t be read.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(details: try values.decode(ChromeExtension.self, forKey: .details))
        icon = try values.decodeIfPresent(Data.self, forKey: .icon)
        events = try values.decodeIfPresent(Set<String>.self, forKey: .events) ?? []
        next = try values.decodeIfPresent(ChromeExtension.self, forKey: .next)
        // Lists from before the switches have neither. In any other, a choice that can’t be read is damage, and the
        // person may have turned the extension off.
        let isOld = !values.contains(.choice) && !values.contains(.form)
        choice = (try? values.decode(ChromeChoice.self, forKey: .choice)) ?? ChromeChoice(enabled: isOld)
        form = (try? values.decodeIfPresent(Int.self, forKey: .form)) ?? 1
        digest = try values.decodeIfPresent(String.self, forKey: .digest)
        nextDigest = try values.decodeIfPresent(String.self, forKey: .nextDigest)
        if values.contains(.withdrawal), (try? values.decodeNil(forKey: .withdrawal)) != true {
            // One that can’t be read is still a warning. The next check replaces it.
            withdrawal = (try? values.decode(ChromeStore.Withdrawal.self, forKey: .withdrawal)) ?? .harmful
        }
        offer = try? values.decodeIfPresent(String.self, forKey: .offer)
        removing = values.contains(.removing) && (try? values.decode(Bool.self, forKey: .removing)) != false
    }
}

#if DEBUG
    extension ChromeStore {
        /// Creates an installer with one made-up extension for offline screens.
        ///
        /// - Parameter reviewing: Whether another made-up extension waits for the person’s decision.
        /// - Returns: An installer that keeps its list in a new temporary folder.
        static func sample(reviewing: Bool) -> ChromeStore {
            let store = ChromeStore(
                folder: .temporaryDirectory.appending(path: "Sample-" + UUID().uuidString), tabs: ChromeTabs())
            func item(_ letter: String, _ name: String, _ permissions: [String], _ sites: [String]) -> Item {
                Item(
                    details: ChromeExtension(
                        id: String(repeating: letter, count: 32), name: name, version: "2.4",
                        summary: "Keeps the garden pages tidy while you read.", permissions: permissions, sites: sites,
                        popup: "popup.html", options: "options.html", icon: nil))
            }
            var scripts = item("a", "Fern Shade", ["storage", "tabs", "userScripts"], ["<all_urls>"])
            scripts.details.commands = [
                ChromeExtension.Command(id: ChromeExtension.Command.button, title: "", keys: "Ctrl+Shift+Y"),
                ChromeExtension.Command(id: "shade", title: "Shade this garden page", keys: nil),
            ]
            store.items = [scripts]
            if reviewing {
                store.phase = .review(
                    item("b", "Moss Notes", ["cookies", "declarativeNetRequest"], ["https://garden.example/*"]))
            }
            return store
        }
    }
#endif
