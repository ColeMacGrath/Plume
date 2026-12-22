import Foundation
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
        var id: String { details.id }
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
    /// Whether an update waits for the next start of Chromium.
    var waiting: Bool { items.contains { $0.next != nil } }

    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var workspace: URL?
    @ObservationIgnored private var added: String?
    private let folder: URL
    private let checkedKey = "chromeStore.checked"

    /// The hosts that serve packages.
    nonisolated static let hosts = ["clients2.google.com", "clients2.googleusercontent.com"]

    /// Reads the installed list without starting Chromium.
    ///
    /// - Parameter folder: Where Plume keeps names, icons and access. Tests supply their own.
    init(folder: URL = .applicationSupportDirectory.appending(path: "Chrome Extensions", directoryHint: .isDirectory)) {
        self.folder = folder
        let file = folder.appending(path: "Installed.json")
        if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 32 << 20,
            let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Item].self, from: data)
        {
            items = saved
        }
        let tabs = ChromeTabs.shared
        for item in items { tabs.restore(item.id, events: item.events) }
        tabs.find = { [weak self] id in self?.items.first { $0.id == id }?.details }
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
        guard case .review(var item) = phase, let workspace, job == nil else { return }
        phase = .adding(item)
        job = Task { [weak self] in
            let done = await ChromiumEngine.shared.install(item.id, folder: Self.files(workspace))
            guard let self else { return }
            job = nil
            if done {
                item.events = items.first { $0.id == item.id }?.events ?? []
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
        guard items.contains(where: { $0.id == id }), await ChromiumEngine.shared.uninstall(id) else { return false }
        items.removeAll { $0.id == id }
        save()
        ChromeTabs.shared.remove(id)
        ChromiumEngine.shared.restart()
        return true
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
        guard refresh == nil, job == nil, !items.isEmpty, abs(now.timeIntervalSince(last)) > 86_400,
            let route = proxy.map({ $0.updateRoute(hosts: Self.hosts) }) ?? []
        else { return }
        let current = items
        refresh = Task { [weak self] in
            defer { self?.refresh = nil }
            let versions = current.map { ($0.id, ($0.next ?? $0.details).version) }
            guard let newer = try? await Self.newer(than: versions, route: route) else { return }
            UserDefaults.standard.set(now, forKey: self?.checkedKey ?? "")
            for id in newer {
                guard !Task.isCancelled, let ready = try? await Self.fetch(id, route: route, progress: { _ in }) else {
                    continue
                }
                defer { try? FileManager.default.removeItem(at: ready.workspace) }
                guard let self, let index = items.firstIndex(where: { $0.id == id }),
                    !ready.item.details.wantsMore(than: items[index].details),
                    await ChromiumEngine.shared.install(id, folder: Self.files(ready.workspace)),
                    let place = items.firstIndex(where: { $0.id == id })
                else { continue }
                items[place].next = ready.item.details
                items[place].icon = ready.item.icon ?? items[place].icon
                save()
            }
        }
    }

    /// Records that Chromium started again and now runs every waiting version.
    func engineStarted() {
        ChromeTabs.shared.engineStarted(added: added)
        added = nil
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

#if DEBUG
    extension ChromeStore {
        /// Creates an installer with one made-up extension for offline screens.
        ///
        /// - Parameter reviewing: Whether another made-up extension waits for the person’s decision.
        /// - Returns: An installer that keeps its list in a new temporary folder.
        static func sample(reviewing: Bool) -> ChromeStore {
            let store = ChromeStore(folder: .temporaryDirectory.appending(path: "Sample-" + UUID().uuidString))
            func item(_ letter: String, _ name: String, _ permissions: [String], _ sites: [String]) -> Item {
                Item(
                    details: ChromeExtension(
                        id: String(repeating: letter, count: 32), name: name, version: "2.4",
                        summary: "Keeps the garden pages tidy while you read.", permissions: permissions, sites: sites,
                        popup: "popup.html", options: "options.html", icon: nil))
            }
            store.items = [item("a", "Fern Shade", ["storage", "tabs"], ["<all_urls>"])]
            if reviewing {
                store.phase = .review(
                    item("b", "Moss Notes", ["cookies", "declarativeNetRequest"], ["https://garden.example/*"]))
            }
            return store
        }
    }
#endif
