import AppKit
import Network
import Observation

/// Installs Chrome Web Store extensions into Plume’s Chromium engine.
///
/// Plume never runs a page’s claim that something should be installed. The person starts each installation from
/// Plume’s own controls, reads what the extension can do, and agrees. The package must carry the store’s signature.
/// Chromium loads extensions only when it starts, so a change restarts the engine and reopens its pages.
@Observable final class ChromeStore {
    /// The app’s only installer, since the engine is one process.
    static let shared = ChromeStore()

    /// One extension on this Mac.
    struct Item: Codable, Equatable, Identifiable {
        /// What its verified package declares.
        var details: ChromeExtension
        /// The largest icon in the package, if it has a readable one.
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
        var id: String { details.id }
        /// The extension with the access it has now.
        var current: ChromeExtension { details.with(choice) }
    }

    /// Increases when Plume prepares extensions differently, so installed ones are fetched and prepared again.
    nonisolated static let form = 3

    /// What the Chrome Web Store says about an extension it no longer offers.
    enum Withdrawal: String, Codable, Sendable {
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
    /// Whether an update waits for the next start of Chromium.
    var waiting: Bool { items.contains { $0.next != nil } }

    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var workspace: URL?
    @ObservationIgnored private var added: String?
    @ObservationIgnored private var decision: CheckedContinuation<Bool, Never>?
    private let folder: URL
    private let tabs: ChromeTabs
    private let checkedKey = "chromeStore.checked"

    /// The hosts that serve packages.
    nonisolated static let hosts = ["clients2.google.com", "clients2.googleusercontent.com"]

    /// Reads the installed list without starting Chromium.
    ///
    /// - Parameters:
    ///   - folder: Where Plume keeps names, icons and access. Tests supply their own.
    ///   - tabs: What extensions ask about pages. Tests supply their own, so they never answer for the app.
    init(
        folder: URL = .applicationSupportDirectory.appending(path: "Chrome Extensions", directoryHint: .isDirectory),
        tabs: ChromeTabs = .shared
    ) {
        self.folder = folder
        self.tabs = tabs
        let file = folder.appending(path: "Installed.json")
        if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 32 << 20,
            let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Item].self, from: data)
        {
            items = saved
        }
        for item in items { tabs.restore(item.id, events: item.events) }
        tabs.decide = { [weak self] request in await self?.ask(request) ?? false }
        tabs.find = { [weak self] id in self?.items.first { $0.id == id && $0.choice.enabled }?.current }
        tabs.keys = { [weak self] id in self?.items.first { $0.id == id }.map { self?.keys(of: $0) ?? [:] } ?? [:] }
        tabs.remember = { [weak self] id, events in
            guard let self, let index = items.firstIndex(where: { $0.id == id }) else { return }
            items[index].events = events
            save()
        }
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
        // The extension runs in every space, so its download follows the rules of all of them.
        guard let route = proxy.map({ $0.updateRoute(hosts: Self.hosts, everySpace: true) }) ?? [] else {
            phase = .failed(.policy)
            return
        }
        let installed = items.first { $0.id == id }?.details.version
        job = Task { [weak self] in
            do {
                let ready = try await Self.fetch(id, route: route) { percent in
                    await MainActor.run {
                        if self?.job != nil { self?.phase = percent < 100 ? .downloading(percent) : .checking }
                    }
                }
                guard let self, !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: ready.workspace)
                    return
                }
                workspace = ready.workspace
                if let installed, Self.isVersion(installed, newerThan: ready.item.details.version) {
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

    /// Adds the reviewed extension and restarts Chromium.
    func add() {
        // One change at a time, or an older choice could be written over a switch that is just turning off.
        guard case .review(var item) = phase, let workspace, job == nil, !changing.contains(item.id) else { return }
        phase = .adding(item)
        changing.insert(item.id)
        job = Task { [weak self] in
            guard let self else { return }
            defer { changing.remove(item.id) }
            let earlier = items.first { $0.id == item.id }
            item.events = earlier?.events ?? []
            // Accepting more access for an installed extension keeps its switches. A new one starts without any.
            item.choice = earlier?.choice ?? ChromeChoice()
            item.choice.enabled = true
            let done = await ChromiumEngine.shared.install(item.id, folder: Self.files(workspace))
            job = nil
            // Chromium runs only the files in this list, so an unsaved one would never start.
            if done, put(item) {
                clean()
                phase = .idle
                target = nil
                added = item.id
                ChromiumEngine.shared.restart()
            } else {
                clean()
                phase = .failed(.storage)
            }
        }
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
    /// - Parameter id: The installed extension.
    /// - Returns: False when Chromium didn’t accept the change, which leaves the extension installed.
    func remove(_ id: String) async -> Bool {
        // A switch that is still being saved could otherwise come back after the removal.
        guard items.contains(where: { $0.id == id }), !changing.contains(id) else { return false }
        changing.insert(id)
        defer { changing.remove(id) }
        guard await ChromiumEngine.shared.uninstall(id) else { return false }
        items.removeAll { $0.id == id }
        withdrawn.removeAll { $0.id == id }
        save()
        tabs.remove(id)
        ChromiumEngine.shared.restart()
        return true
    }

    // MARK: Switches

    /// Why a switch didn’t move.
    enum Refusal: Error {
        /// The extension is gone, or never asked for this.
        case unavailable
        /// Chromium didn’t confirm the change, so nothing changed.
        case storage
    }

    /// Turns an extension on or off without deleting anything it saved.
    ///
    /// - Parameters:
    ///   - id: The installed extension.
    ///   - enabled: Whether Chromium loads it.
    /// - Throws: ``Refusal`` when nothing changed, including for an extension that the store found harmful.
    func setEnabled(_ id: String, _ enabled: Bool) async throws {
        guard !enabled || items.first(where: { $0.id == id })?.withdrawal != .harmful else { throw Refusal.unavailable }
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
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].choice.pinned = pinned
        save()
    }

    /// The keys that run each command of an extension now.
    ///
    /// A developer’s suggestion counts only while no menu and no other extension uses the same keys.
    ///
    /// - Parameter item: The installed extension.
    /// - Returns: Keys by command. A command without keys is absent.
    func keys(of item: Item) -> [String: ChromeShortcut] {
        var result: [String: ChromeShortcut] = [:]
        let others = items.filter { $0.id != item.id && $0.choice.enabled }
        let taken = others.flatMap { $0.choice.shortcuts.values.compactMap { ChromeShortcut($0) } }
        // The first extension in the list keeps a suggestion that two of them make.
        let earlier = others.prefix { $0.details.name.localizedStandardCompare(item.details.name) == .orderedAscending }
            .flatMap { other in
                other.details.commands.filter { other.choice.shortcuts[$0.id] == nil }.compactMap(\.keys)
                    .compactMap { ChromeShortcut($0) }
            }
        for command in item.details.commands {
            if let chosen = item.choice.shortcuts[command.id] {
                result[command.id] = ChromeShortcut(chosen)
            } else if let keys = command.keys.flatMap({ ChromeShortcut($0) }), !taken.contains(keys),
                !earlier.contains(keys), !result.values.contains(keys), !keys.isTaken(in: NSApplication.shared.mainMenu)
            {
                result[command.id] = keys
            }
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
        guard let index = items.firstIndex(where: { $0.id == id }),
            items[index].details.commands.contains(where: { $0.id == command })
        else { return false }
        if let keys {
            let used = items.filter(\.choice.enabled).contains { item in
                self.keys(of: item).contains { $0.value == keys && !(item.id == id && $0.key == command) }
            }
            guard !used, !keys.isTaken(in: NSApplication.shared.mainMenu) else { return false }
        }
        items[index].choice.shortcuts[command] = keys?.text ?? ""
        save()
        return true
    }

    // Chromium starts only with what this list says, so the change is safe once the list is on disk.
    private func change(_ id: String, _ edit: (inout ChromeChoice) -> Void) async throws {
        guard let item = items.first(where: { $0.id == id }), !changing.contains(id) else { throw Refusal.unavailable }
        var choice = item.choice
        edit(&choice)
        guard choice != item.choice else { return }
        changing.insert(id)
        defer { changing.remove(id) }
        guard let index = items.firstIndex(where: { $0.id == id }) else { throw Refusal.unavailable }
        items[index].choice = choice
        guard save() else {
            items[index].choice = item.choice
            throw Refusal.storage
        }
        if !choice.enabled { tabs.silence(id) }
        // Open profiles hear it now, and the next start brings it to every one.
        await ChromiumEngine.shared.choose(id, choice)
        await ChromiumEngine.shared.restartAndWait()
    }

    /// The extensions Chromium may load, with their exact files and the person’s choices.
    ///
    /// The engine asks for this before Chromium starts and loads nothing else, whatever its folders hold.
    var approvals: [ChromeApproval] {
        items.filter(\.choice.enabled).map {
            ChromeApproval(id: $0.id, digests: [$0.digest, $0.nextDigest].compactMap { $0 }, choice: $0.choice)
        }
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
        let last = UserDefaults.standard.object(forKey: checkedKey) as? Date ?? .distantPast
        let outdated = Set(items.filter { $0.form < Self.form }.map(\.id))
        guard refresh == nil, job == nil, !items.isEmpty,
            abs(now.timeIntervalSince(last)) > (outdated.isEmpty ? 86_400 : 600)
        else { return }
        let route = proxy.map { $0.updateRoute(hosts: Self.hosts, everySpace: true) } ?? []
        paused = route == nil
        guard let route else { return }
        let current = items
        refresh = Task { [weak self] in
            defer { self?.refresh = nil }
            // Files from an earlier form are fetched again even when the store has nothing newer.
            let versions = current.map { ($0.id, outdated.contains($0.id) ? "0" : ($0.next ?? $0.details).version) }
            guard let answer = try? await Self.check(versions, route: route) else { return }
            UserDefaults.standard.set(now, forKey: self?.checkedKey ?? "")
            await self?.withdraw(Self.standing(answer, of: current.map(\.id)))
            for id in Self.newer(answer, than: versions) {
                guard !Task.isCancelled, let ready = try? await Self.fetch(id, route: route, progress: { _ in }) else {
                    continue
                }
                defer { try? FileManager.default.removeItem(at: ready.workspace) }
                await self?.stage(ready)
            }
        }
    }

    // Keeps a newer version for the next start. Nobody can remove or switch the extension meanwhile, because files that
    // arrive during a removal would bring it back.
    private func stage(_ ready: Ready) async {
        let id = ready.item.id
        guard !changing.contains(id), job == nil, let index = items.firstIndex(where: { $0.id == id }),
            !ready.item.details.wantsMore(than: items[index].details),
            !Self.isVersion((items[index].next ?? items[index].details).version, newerThan: ready.item.details.version)
        else { return }
        changing.insert(id)
        defer { changing.remove(id) }
        let earlier = items[index]
        // Listed first, so a crash in between leaves files that Chromium may load.
        items[index].next = ready.item.details
        items[index].nextDigest = ready.item.digest
        if save(), await ChromiumEngine.shared.install(id, folder: Self.files(ready.workspace)) {
            items[index].form = Self.form
            items[index].icon = ready.item.icon ?? items[index].icon
        } else {
            items[index].next = earlier.next
            items[index].nextDigest = earlier.nextDigest
        }
        save()
    }

    /// Turns off extensions that the store withdrew, and keeps what they saved.
    ///
    /// The person hears about each one once. An extension that was only taken down can be turned on again.
    ///
    /// - Parameter standing: What the store said, from ``standing(_:of:)``.
    func withdraw(_ standing: [String: Withdrawal?]) async {
        let before = items
        var stopped = false
        for index in items.indices {
            guard let said = standing[items[index].id], said != items[index].withdrawal,
                // A harmful extension that later disappears from the store is still harmful.
                !(items[index].withdrawal == .harmful && said == .removed)
            else { continue }
            items[index].withdrawal = said
            guard said != nil, items[index].choice.enabled else { continue }
            items[index].choice.enabled = false
            tabs.silence(items[index].id)
            withdrawn.append(items[index])
            stopped = true
        }
        if items != before { save() }
        if stopped { await ChromiumEngine.shared.restartAndWait() }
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
        let before = items
        for index in items.indices {
            guard let digest = running[items[index].id] else { continue }
            if let next = items[index].next, items[index].nextDigest == nil || digest == items[index].nextDigest {
                items[index].details = next
                items[index].next = nil
                items[index].nextDigest = nil
            }
            // The engine loads only files from this list, or accepts an extension from before the list once.
            items[index].digest = digest
            // A version that no longer wants scripts also ends the agreement.
            if !scripting.contains(items[index].id) { items[index].choice.userScripts = false }
        }
        if items != before { save() }
    }

    // MARK: Parts

    private struct Ready: Sendable {
        let item: Item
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

    private func put(_ item: Item) -> Bool {
        let earlier = items
        items.removeAll { $0.id == item.id }
        items.append(item)
        items.sort { $0.details.name.localizedStandardCompare($1.details.name) == .orderedAscending }
        if save() { return true }
        items = earlier
        return false
    }

    /// Writes the whole list.
    ///
    /// - Returns: Whether it is on disk.
    @discardableResult private func save() -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(items).write(
                to: folder.appending(path: "Installed.json"), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func clean() {
        if let workspace { try? FileManager.default.removeItem(at: workspace) }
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

    /// Reads which extensions have another version from the store’s answer.
    ///
    /// The answer only decides what to download. Every package is verified by itself.
    ///
    /// - Parameters:
    ///   - answer: The store’s XML.
    ///   - current: Identifiers with their installed versions.
    /// - Returns: Identifiers whose store version is higher.
    nonisolated static func newer(_ answer: Data, than current: [(id: String, version: String)]) -> [String] {
        guard answer.count <= 1 << 20 else { return [] }
        let text = String(decoding: answer, as: UTF8.self)
        return current.compactMap { item in
            guard let app = text.firstRange(of: "appid=\"\(item.id)\"") else { return nil }
            let rest = text[app.upperBound...]
            let section = rest.firstRange(of: "</app>").map { rest[..<$0.lowerBound] } ?? rest
            guard let version = section.firstMatch(of: /<updatecheck[^>]*\sversion="([0-9.]{1,64})"/)?.1 else {
                return nil
            }
            return isVersion(String(version), newerThan: item.version) ? item.id : nil
        }
    }

    private nonisolated static func isVersion(_ version: String, newerThan other: String) -> Bool {
        version.compare(other, options: .numeric) == .orderedDescending
    }

    /// Reads which extensions the store still offers from its answer.
    ///
    /// Silence means nothing. Only the store’s own words about an extension count.
    ///
    /// - Parameters:
    ///   - answer: The store’s XML.
    ///   - installed: Identifiers to look for.
    /// - Returns: Every extension the store spoke about, with nil for one it still offers.
    nonisolated static func standing(_ answer: Data, of installed: [String]) -> [String: Withdrawal?] {
        guard answer.count <= 1 << 20 else { return [:] }
        let text = String(decoding: answer, as: UTF8.self)
        let apps = text.matches(of: /<app [^>]*>/)
        var result: [String: Withdrawal?] = [:]
        for id in installed {
            guard let app = apps.first(where: { $0.output.contains("appid=\"\(id)\"") })?.output else { continue }
            if app.contains("status=\"error-unknownApplication\"") {
                result.updateValue(.removed, forKey: id)
                continue
            }
            let rest = text[app.endIndex...]
            let section = rest.firstRange(of: "</app>").map { rest[..<$0.lowerBound] } ?? rest
            guard let check = section.firstMatch(of: /<updatecheck[^>]*>/)?.output else { continue }
            let harmful = check.contains("_malware=\"true\"")
            let refused = ["_policy_violation", "_potentially_uws"].contains { check.contains($0 + "=\"true\"") }
            result.updateValue(harmful ? .harmful : refused ? .removed : nil, forKey: id)
        }
        return result
    }

    @concurrent private nonisolated static func check(
        _ current: [(id: String, version: String)], route: [ProxyConfiguration]
    ) async throws -> Data {
        guard let chromium,
            let url = address(current.map { ($0.id, $0.version) }, chromium: chromium, checking: true)
        else { throw Issue.network }
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try await BoundedDownload.fetch(
            url, to: file, limit: 1 << 20, configuration: BoundedDownload.configuration(route), allowed: allowed
        ) { _ in }
        return try Data(contentsOf: file)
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
                data.count <= 524_288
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

extension ChromeStore.Item {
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
        choice = (try? values.decodeIfPresent(ChromeChoice.self, forKey: .choice)) ?? ChromeChoice()
        form = try values.decodeIfPresent(Int.self, forKey: .form) ?? 1
        digest = try values.decodeIfPresent(String.self, forKey: .digest)
        nextDigest = try values.decodeIfPresent(String.self, forKey: .nextDigest)
        withdrawal = try values.decodeIfPresent(ChromeStore.Withdrawal.self, forKey: .withdrawal)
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
