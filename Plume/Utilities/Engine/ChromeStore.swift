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
        var id: String { details.id }
        /// The extension with the access it has now.
        var current: ChromeExtension { details.with(choice) }
    }

    /// Increases when Plume prepares extensions differently, so installed ones are fetched and prepared again.
    nonisolated static let form = 2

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
        /// Protection rules stop this download.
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
    /// Whether an update waits for the next start of Chromium.
    var waiting: Bool { items.contains { $0.next != nil } }

    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var workspace: URL?
    @ObservationIgnored private var added: String?
    @ObservationIgnored private var corrected = false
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
        guard let route = proxy.map({ $0.updateRoute(hosts: Self.hosts) }) ?? [] else {
            phase = .failed(.policy)
            return
        }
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
            // The engine may remember an older decision, so it hears this one before the files.
            var done = await ChromiumEngine.shared.choose(item.id, item.choice)
            if done { done = await ChromiumEngine.shared.install(item.id, folder: Self.files(workspace)) }
            job = nil
            if done {
                put(item)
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
    /// - Throws: ``Refusal`` when nothing changed.
    func setEnabled(_ id: String, _ enabled: Bool) async throws {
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

    // The engine saves the choice first. Plume shows it only once Chromium can no longer start without it.
    private func change(_ id: String, _ edit: (inout ChromeChoice) -> Void) async throws {
        guard let item = items.first(where: { $0.id == id }), !changing.contains(id) else { throw Refusal.unavailable }
        var choice = item.choice
        edit(&choice)
        guard choice != item.choice else { return }
        changing.insert(id)
        defer { changing.remove(id) }
        guard await ChromiumEngine.shared.choose(id, choice), let index = items.firstIndex(where: { $0.id == id })
        else { throw Refusal.storage }
        // Keys and the pin may have changed while the engine answered.
        choice.shortcuts = items[index].choice.shortcuts
        choice.pinned = items[index].choice.pinned
        items[index].choice = choice
        save()
        if !choice.enabled { tabs.silence(id) }
        await ChromiumEngine.shared.restartAndWait()
    }

    /// Compares what Chromium really loaded with the person’s choices.
    ///
    /// A script permission that Plume doesn’t know about is taken back at once.
    ///
    /// - Parameters:
    ///   - running: Extensions in this run of Chromium.
    ///   - scripting: Those that may run scripts no store reviewed.
    private func reconcile(running: Set<String>, scripting: Set<String>) {
        missing = Set(items.filter { $0.choice.enabled && !running.contains($0.id) }.map(\.id))
        var changed = false
        for index in items.indices where running.contains(items[index].id) {
            if items[index].choice.userScripts, !scripting.contains(items[index].id) {
                items[index].choice.userScripts = false
                changed = true
                // The engine forgets it too, so nothing can bring an old agreement back later.
                let id = items[index].id
                Task {
                    guard let choice = items.first(where: { $0.id == id })?.choice else { return }
                    _ = await ChromiumEngine.shared.choose(id, choice)
                }
            }
        }
        if changed { save() }
        let wrong = running.filter { id in
            // Code that Plume can’t show in its list doesn’t run either. What it saved stays.
            guard let choice = items.first(where: { $0.id == id })?.choice else {
                return tabs.find(id) == nil
            }
            return !choice.enabled || (scripting.contains(id) && !choice.userScripts)
        }
        // Twice in a row would mean the engine can’t save, and pages would reload without end.
        if wrong.isEmpty { corrected = false }
        guard !wrong.isEmpty, !corrected else { return }
        corrected = true
        Task {
            for id in wrong {
                var choice = items.first { $0.id == id }?.choice ?? ChromeChoice()
                if !items.contains(where: { $0.id == id }) { choice.enabled = false }
                guard await ChromiumEngine.shared.choose(id, choice) else { return }
            }
            ChromiumEngine.shared.restart()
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
            abs(now.timeIntervalSince(last)) > (outdated.isEmpty ? 86_400 : 600),
            let route = proxy.map({ $0.updateRoute(hosts: Self.hosts) }) ?? []
        else { return }
        let current = items
        refresh = Task { [weak self] in
            defer { self?.refresh = nil }
            // Files from an earlier form are fetched again even when the store has nothing newer.
            let versions = current.map { ($0.id, outdated.contains($0.id) ? "0" : ($0.next ?? $0.details).version) }
            guard let newer = try? await Self.newer(than: versions, route: route) else { return }
            UserDefaults.standard.set(now, forKey: self?.checkedKey ?? "")
            for id in newer {
                guard !Task.isCancelled, let ready = try? await Self.fetch(id, route: route, progress: { _ in }) else {
                    continue
                }
                defer { try? FileManager.default.removeItem(at: ready.workspace) }
                guard let self, let index = items.firstIndex(where: { $0.id == id }),
                    // A version that arrives during a removal would bring the extension back.
                    !changing.contains(id), !ready.item.details.wantsMore(than: items[index].details),
                    await ChromiumEngine.shared.install(id, folder: Self.files(ready.workspace)),
                    let place = items.firstIndex(where: { $0.id == id })
                else { continue }
                items[place].next = ready.item.details
                items[place].form = Self.form
                items[place].icon = ready.item.icon ?? items[place].icon
                save()
            }
        }
    }

    /// Records that Chromium started again and now runs every waiting version.
    ///
    /// - Parameters:
    ///   - running: Extensions that the engine loaded, or nil when it didn’t say.
    ///   - scripting: Those that may run scripts no store reviewed.
    func engineStarted(running: Set<String>?, scripting: Set<String>) {
        tabs.engineStarted(added: added)
        added = nil
        if let running { reconcile(running: running, scripting: scripting) }
        guard waiting else { return }
        for index in items.indices {
            guard let next = items[index].next else { continue }
            items[index].details = next
            items[index].next = nil
        }
        save()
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

    private func put(_ item: Item) {
        items.removeAll { $0.id == item.id }
        items.append(item)
        items.sort { $0.details.name.localizedStandardCompare($1.details.name) == .orderedAscending }
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(items).write(
                to: folder.appending(path: "Installed.json"), options: .atomic)
        } catch {
            // Chromium keeps the files. The next change writes the whole list again.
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
    private nonisolated static let chromium: String? = {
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
            return String(version).compare(item.version, options: .numeric) == .orderedDescending ? item.id : nil
        }
    }

    @concurrent private nonisolated static func newer(
        than current: [(id: String, version: String)], route: [ProxyConfiguration]
    ) async throws -> [String] {
        guard let chromium,
            let url = address(current.map { ($0.id, $0.version) }, chromium: chromium, checking: true)
        else { throw Issue.network }
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try await BoundedDownload.fetch(
            url, to: file, limit: 1 << 20, configuration: BoundedDownload.configuration(route), allowed: allowed
        ) { _ in }
        return newer(try Data(contentsOf: file), than: current)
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
            return Ready(item: Item(details: details, icon: icon), workspace: workspace)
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
        // The engine keeps its own record, so a lost one here shows switches as off until Chromium says otherwise.
        choice = (try? values.decodeIfPresent(ChromeChoice.self, forKey: .choice)) ?? ChromeChoice()
        form = try values.decodeIfPresent(Int.self, forKey: .form) ?? 1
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
