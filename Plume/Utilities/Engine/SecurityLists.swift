import Foundation
import Network

/// Keeps Chromium’s list of refused certificates current while the person uses Chromium.
///
/// Chromium’s own updater stays off, because it would fetch other components and doesn’t know the rules of each
/// space. Plume downloads this one list over a route that every space allows, or not at all.
@Observable final class SecurityLists {
    /// The app’s list, shared by every space because Chromium keeps one for the whole process.
    static let shared = SecurityLists()

    /// The hosts that serve the list.
    nonisolated static let hosts = ["clients2.google.com", "edgedl.me.gvt1.com"]

    /// Whether Plume may contact Google for the list.
    ///
    /// Turning it off removes the saved list. Chromium stops using it at its next start.
    var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            choice.write(enabled)
            next = .distantPast
            guard !enabled else { return }
            job?.cancel()
            checked = nil
            defaults.removeObject(forKey: Self.checkedKey)
            try? FileManager.default.removeItem(at: file)
        }
    }
    /// When Plume last confirmed that it has the current list.
    private(set) var checked: Date?

    @ObservationIgnored private(set) var job: Task<Void, Never>?
    @ObservationIgnored private var next = Date.distantPast
    private let defaults: UserDefaults
    private let folder: URL
    private let source: Source
    private let choice: SealedSwitch
    private var file: URL { folder.appending(path: "SecurityList.crx3") }

    private static let checkedKey = "chromium.securityLists.checked"
    /// The shortest time between two successful checks.
    ///
    /// Google publishes several lists a day.
    private static let interval: TimeInterval = 6 * 3600

    /// Where lists come from and whose signature they need.
    nonisolated struct Source: Sendable {
        /// The component’s identifier.
        var id = SecurityList.id
        /// SHA-256 of the key that must sign every package.
        var publisher = ChromePackage.store
        /// The list that was current when this version of Plume was made.
        ///
        /// An older one is a replay.
        var oldest = "11012"
        /// Sets one test’s receipt apart from the others.
        var scope = ""
        /// The version named in requests, or nil when this copy has no engine.
        var chromium = ChromeStore.chromium
        /// Whether this copy may use the network at all.
        var connects = SecurityLists.connects
        /// Turns a permitted route into a session policy.
        var configuration: @Sendable ([ProxyConfiguration]) -> URLSessionConfiguration = SecurityLists.configuration
        /// Hands a verified list to a running engine and waits until Chromium has it.
        var use: @MainActor @Sendable (SecurityList) async -> Void = { await ChromiumEngine.shared.use($0) }
    }

    /// Reads the saved choice without contacting anyone.
    ///
    /// - Parameters:
    ///   - defaults: Where the choice is kept. Tests supply their own.
    ///   - folder: Where the last package is kept. Tests supply their own.
    ///   - source: The service and signer. Tests supply an offline one.
    init(
        defaults: UserDefaults = .standard,
        folder: URL = .applicationSupportDirectory.appending(path: "Chromium Security", directoryHint: .isDirectory),
        source: Source = Source()
    ) {
        self.defaults = defaults
        self.folder = folder
        self.source = source
        choice = SealedSwitch(key: "chromium.securityLists", safe: true, defaults: defaults, scope: source.scope)
        enabled = choice.read()
        checked = defaults.object(forKey: Self.checkedKey) as? Date
    }

    /// Whether the proxy rules of every space leave one allowed route to Google.
    ///
    /// - Parameter proxy: The app’s routing policy.
    /// - Returns: False while the kill switch is on, or when spaces need different proxies.
    static func permitted(_ proxy: ProxyController) -> Bool {
        proxy.updateRoute(hosts: hosts, everySpace: true) != nil
    }

    /// Looks for a newer list at most every six hours, and ten minutes after a failure.
    ///
    /// Call it when the person opens or returns to Chromium. Nothing runs on a timer. A change to any proxy rule
    /// stops a download that already started.
    ///
    /// - Parameters:
    ///   - proxy: Decides whether and how Plume may reach Google. Without it nothing is contacted.
    ///   - now: The current time.
    func update(proxy: ProxyController?, now: Date = .now) {
        // A clock set back must not stop checks until it catches up.
        let recent = checked.map { abs(now.timeIntervalSince($0)) < Self.interval } ?? false
        guard source.connects, enabled, job == nil, !recent, now >= next, let proxy else { return }
        next = now.addingTimeInterval(600)
        job = Task(priority: .utility) { [self] in
            defer { job = nil }
            await proxy.load()
            guard !Task.isCancelled, enabled, let route = proxy.updateRoute(hosts: Self.hosts, everySpace: true) else {
                return next = .distantPast
            }
            let revision = proxy.revision
            let token = proxy.addObserver { [weak self] in self?.job?.cancel() }
            defer { proxy.removeObserver(token) }
            let saved = try? await Self.read(file, source: source)
            let found = try? await Self.fetch(newerThan: saved?.version, route: route, source: source)
            guard !Task.isCancelled, enabled, proxy.revision == revision else { return next = .distantPast }
            guard let found else { return }
            if let package = found.package {
                guard (try? await Self.save(package, to: file)) != nil else { return }
                // Turned off while the file was written, so it goes too.
                guard enabled else { return (try? FileManager.default.removeItem(at: file)) ?? () }
            }
            checked = now
            defaults.set(now, forKey: Self.checkedKey)
            if let list = found.list { await source.use(list) }
        }
    }

    /// Gives a newly started engine the last list, checked again because it was on disk.
    ///
    /// Returns once Chromium has it, so the first page can wait for that.
    func engineStarted() async {
        guard enabled else { return }
        let list = try? await Self.read(file, source: source)
        guard enabled else { return }
        // Without a usable list, the next visit to Chromium may ask for one at once.
        guard let list else { return checked = nil }
        await source.use(list)
    }

    // MARK: Parts

    private nonisolated struct Answer: Sendable {
        var package: Data?
        var list: SecurityList?
    }

    /// Development copies stay offline unless they are asked not to.
    private nonisolated static var connects: Bool {
        #if DEBUG
            CommandLine.arguments.contains("-security-lists")
        #else
            true
        #endif
    }

    private nonisolated static func configuration(_ route: [ProxyConfiguration]) -> URLSessionConfiguration {
        let configuration = BoundedDownload.configuration(route)
        // A list is about 40 KB, so a personal hotspot doesn’t delay it. Low Data Mode still does.
        configuration.allowsExpensiveNetworkAccess = true
        configuration.timeoutIntervalForResource = 120
        return configuration
    }

    private nonisolated static func allowed(_ url: URL) -> Bool {
        BoundedDownload.plain(url) && url.host().map(hosts.contains) == true
    }

    @concurrent private nonisolated static func read(_ file: URL, source: Source) async throws -> SecurityList {
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= SecurityList.limit else {
            throw ChromePackage.Failure.malformed
        }
        let list = try SecurityList(Data(contentsOf: file), id: source.id, publisher: source.publisher)
        guard list.version == source.oldest || list.isNewer(than: source.oldest) else {
            throw ChromePackage.Failure.mismatch
        }
        return list
    }

    @concurrent private nonisolated static func save(_ package: Data, to file: URL) async throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try package.write(to: file, options: .atomic)
    }

    /// Asks for the current version first, so an unchanged list costs about one kilobyte.
    @concurrent private nonisolated static func fetch(
        newerThan version: String?, route: [ProxyConfiguration], source: Source
    ) async throws -> Answer {
        let current = version ?? "0"
        let answer = try await download(checking: true, limit: 65_536, route: route, source: source)
        guard confirms(answer, id: source.id) else { throw URLError(.cannotParseResponse) }
        guard ChromeStore.newer(answer, than: [(source.id, current)]) == [source.id] else { return Answer() }
        let package = try await download(checking: false, limit: SecurityList.limit, route: route, source: source)
        let list = try SecurityList(package, id: source.id, publisher: source.publisher)
        guard list.isNewer(than: version), list.version == source.oldest || list.isNewer(than: source.oldest) else {
            throw ChromePackage.Failure.mismatch
        }
        return Answer(package: package, list: list)
    }

    /// Whether the service really looked up this component.
    ///
    /// An error isn’t a check, even if the rest of the answer looks right. It may only be tried again sooner.
    ///
    /// - Parameters:
    ///   - answer: The service’s XML.
    ///   - id: The component’s identifier.
    /// - Returns: True for one entry about this component whose own status and update status are both fine.
    nonisolated static func confirms(_ answer: Data, id: String) -> Bool {
        let text = String(decoding: answer, as: UTF8.self)
        func status(_ tag: Substring) -> Substring? {
            tag.firstMatch(of: /\sstatus\s*=\s*["']([^"']*)["']/)?.output.1
        }
        // An entry that closes itself has nothing inside, so what follows belongs to another one.
        let entries = text.matches(of: /<app\s[^>]*[^>\/]>/).filter {
            $0.output.firstMatch(of: /\sappid\s*=\s*["']([^"']*)["']/).map { String($0.output.1) } == id
        }
        guard entries.count == 1, let entry = entries.first, (status(entry.output) ?? "ok") == "ok" else {
            return false
        }
        let rest = text[entry.range.upperBound...]
        let inside = rest[..<(rest.firstRange(of: "</app>")?.lowerBound ?? rest.startIndex)]
        let checks = inside.matches(of: /<updatecheck\s[^>]*>/)
        guard checks.count == 1, let result = checks.first.flatMap({ status($0.output) }) else { return false }
        return result == "ok" || result == "noupdate"
    }

    private nonisolated static func download(
        checking: Bool, limit: Int, route: [ProxyConfiguration], source: Source
    ) async throws -> Data {
        guard let chromium = source.chromium,
            let url = ChromeStore.address([(source.id, nil)], chromium: chromium, checking: checking)
        else { throw URLError(.badURL) }
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try await BoundedDownload.fetch(
            url, to: file, limit: limit, configuration: source.configuration(route), allowed: allowed
        ) { _ in }
        return try Data(contentsOf: file)
    }
}
