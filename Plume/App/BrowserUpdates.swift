import AppKit
import Foundation
import Network
import Observation

/// Limits update traffic to Plume’s own releases.
nonisolated enum UpdateTransport {
    /// Accepts GitHub's release redirect and its asset CDN only.
    static func allowed(_ url: URL) -> Bool {
        guard BoundedDownload.plain(url), url.fragment == nil,
            // Nothing may climb out of the folders below, also when it is written as an escape.
            !url.path(percentEncoded: false).split(separator: "/").contains("..")
        else { return false }
        switch url.host() {
        case "github.com": return url.path().hasPrefix("/ColeMacGrath/Plume/releases/download/")
        case "release-assets.githubusercontent.com": return url.path().hasPrefix("/github-production-release-asset/")
        default: return false
        }
    }

    /// Downloads one fixed release asset without storing credentials, cookies or shared caches.
    ///
    /// `expensive` allows a personal hotspot or mobile network. Low Data Mode always waits.
    ///
    /// - Throws: A transport or file error, including unexpected redirects, response status or size.
    static func fetch(
        _ suffix: String, to destination: URL, limit: Int, route: [ProxyConfiguration], expensive: Bool,
        progress: @Sendable (Int) async -> Void = { _ in }
    ) async throws {
        guard let url = URL(string: "https://github.com/ColeMacGrath/Plume/releases/" + suffix) else {
            throw URLError(.badURL)
        }
        let configuration = BoundedDownload.configuration(route)
        configuration.allowsExpensiveNetworkAccess = expensive
        try await download(url, to: destination, limit: limit, configuration: configuration, progress: progress)
    }

    /// Streams the latest whole percentage with bounded buffering.
    ///
    /// Tests supply an offline protocol.
    ///
    /// - Throws: On cancellation, denied redirects, invalid responses or a failed file move.
    static func download(
        _ url: URL, to destination: URL, limit: Int, configuration: URLSessionConfiguration,
        progress: @Sendable (Int) async -> Void
    ) async throws {
        guard
            url.absoluteString == "https://github.com/ColeMacGrath/Plume/releases/latest/download/latest.json"
                || allowed(url)
        else { throw URLError(.badURL) }
        try await BoundedDownload.fetch(
            url, to: destination, limit: limit, configuration: configuration, allowed: allowed, progress: progress)
    }
}

/// One check shared by launch, activation and About, independent of the lifetime of any window.
@Observable final class BrowserUpdates {
    /// Public-facing phases contain only authenticated metadata and local status.
    nonisolated enum Status: Equatable {
        /// The feed or local setup is being checked.
        case checking
        /// The signed build matches this copy. Only a feed that isn’t ``BrowserUpdates/outdated`` shows that it’s the
        /// newest.
        case current
        /// A newer archive is arriving, in whole percentages of its signed size.
        case downloading(UpdateManifest, Int)
        /// The archive is being hashed.
        case verifying(UpdateManifest)
        /// This release can be handed off once quit is confirmed.
        case ready(UpdateManifest)
        /// Progress stopped before the installer could run.
        case failed(Issue)
    }

    /// Safe explanations that never expose transport URLs or filesystem details.
    nonisolated enum Issue: Error {
        /// A local build has no release credentials.
        case local
        /// The app is running outside an approved installation path.
        case location
        /// The current route cannot be used for updates.
        case policy
        /// A transport, connection or server failure.
        case network
        /// A signed statement or archive failed validation.
        case verification
        /// The download could not be staged.
        case storage
    }

    @ObservationIgnored private var requestedRestart: UpdateManifest?

    /// Requests a normal quit for an explicitly chosen update.
    ///
    /// Cancellation clears the request.
    ///
    /// - Parameter release: The signed release shown when the person confirmed.
    func restart(_ release: UpdateManifest) {
        guard status == .ready(release), requestedRestart == nil else { return }
        requestedRestart = release
        // AppKit runs the termination loop until our delegate replies, including any cancellation.
        defer { requestedRestart = nil }
        NSApplication.shared.terminate(nil)
    }

    /// Most recent check, shared even when About is closed.
    private(set) var status = Status.checking
    /// Build handed off on a previous quit that is still newer than this running copy.
    private(set) var unfinished: Int?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var next = Date.distantPast
    private static let attempted = "update.attemptedBuild"

    /// A confirmed decision is retained across network failures and update staging.
    private(set) var chromiumWarning = false
    /// Last successful verification of the release channel, independent of installation.
    private(set) var checked: Date?
    /// The newest verified feed, which also sets what a later one may say.
    private(set) var latest: UpdateManifest?
    private static let feedKey = "update.signedFeed"
    private static let advisoryKey = "update.signedChromiumAdvisory"
    private static let dateKey = "update.lastVerified"

    private static let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String).flatMap { Int($0) }

    /// Whether a verified release waits for the next quit.
    var ready: Bool {
        if case .ready = status { return true }
        return false
    }
    /// Whether this copy has a serious security problem that a later release corrects.
    var critical: Bool { Self.build.flatMap { latest?.critical(for: $0) } == true }
    /// The macOS security release this Mac lacks, which also carries WebKit’s fixes.
    var missingSystem: String? { latest?.missingSystem(ProcessInfo.processInfo.operatingSystemVersion) }
    /// Whether the newest feed is too old to show that nothing newer exists.
    var outdated: Bool { latest?.expired(at: .now) == true }

    private struct Versions: Decodable {
        struct CEF: Decodable { let version: String }
        let cef: CEF
    }

    private static func decision(_ update: UpdateManifest, app: URL) -> Bool? {
        guard let chromium = update.chromium else { return nil }
        let file = app.appending(
            path:
                "Contents/XPCServices/PlumeEngine.xpc/Contents/Helpers/Plume Engine.app/Contents/Resources/Runtime.json"
        )
        guard let data = try? Data(contentsOf: file), data.count <= 65536,
            let runtime = try? JSONDecoder().decode(Versions.self, from: data)
        else { return nil }
        return chromium[runtime.cef.version]
    }

    private func restoreWarning(_ app: URL) {
        let defaults = UserDefaults.standard
        if let date = defaults.object(forKey: Self.dateKey) as? Date, date <= .now { checked = date }
        guard let keys = try? UpdateKeys(app: app) else { return }
        func stored(_ key: String) -> UpdateManifest? {
            defaults.data(forKey: key).flatMap { UpdateManifest.authenticated($0, keys: keys) }
        }
        latest = stored(Self.feedKey)
        if let signed = stored(Self.advisoryKey) { chromiumWarning = Self.decision(signed, app: app) == true }
    }

    /// Stores a verified feed, unless it is older than one seen before.
    ///
    /// - Parameters:
    ///   - update: The verified contents.
    ///   - data: The exact signed bytes, verified again on every launch.
    ///   - keys: The keys of the running app.
    ///   - app: The running app, which names its Chromium version.
    ///   - defaults: Where the feed is kept. Tests supply their own.
    /// - Throws: ``Issue/verification`` for a replayed or altered feed, or a cancellation.
    func accept(
        _ update: UpdateManifest, data: Data, keys: UpdateKeys, app: URL, defaults: UserDefaults = .standard
    ) throws {
        try Task.checkCancellation()
        for key in [Self.feedKey, Self.advisoryKey] {
            let old = defaults.data(forKey: key).flatMap { UpdateManifest.authenticated($0, keys: keys) }
            guard update.follows(old) else { throw Issue.verification }
        }
        defaults.set(data, forKey: Self.feedKey)
        latest = update
        if let affected = Self.decision(update, app: app) {
            defaults.set(data, forKey: Self.advisoryKey)
            chromiumWarning = affected
        }
        checked = .now
        defaults.set(checked, forKey: Self.dateKey)
    }

    /// Defers checks until all update destinations have an allowed, consistent route.
    static func permitted(_ proxy: ProxyController) -> Bool {
        proxy.updateRoute() != nil
    }

    /// Starts or joins a check.
    ///
    /// About bypasses the activation delay, never an installation or network rule.
    ///
    /// - Parameters:
    ///   - proxy: Ordinary browser routing policy.
    ///   - requested: True on opening About and on an explicit retry.
    func check(_ proxy: ProxyController, requested: Bool = false) {
        guard job == nil, requested || Date.now >= next else { return }
        #if DEBUG
            if case .ready = status { return }
            let ready = CommandLine.arguments.contains("-uitest-update-ready")
            if ready || CommandLine.arguments.contains("-uitest-update-progress") {
                var sample = UpdateManifest(
                    product: "offline", build: 1234, bytes: 100, digest: Data(), revision: "", version: "0.0.1",
                    release: "0.0.1.1000")
                if CommandLine.arguments.contains("-uitest-update-notices") {
                    let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
                    sample.systems = [String(major): "\(major).99"]
                    sample.expires = 1
                }
                latest = sample
                unfinished = ready ? sample.build : nil
                status = ready ? .ready(sample) : .downloading(sample, 63)
                return
            }
            if CommandLine.arguments.contains("-uitest-updates") {
                status = status == .failed(.network) ? .current : .failed(.network)
                return
            }
            status = .failed(.local)
        #else
            let app = Bundle.main.bundleURL
            guard Bundle.main.bundleIdentifier == "com.moisesCordova.Plume",
                let version = Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
                let build = Int(version), build > 0,
                Bundle.main.url(forResource: "UpdateKeys", withExtension: "json") != nil,
                FileManager.default.fileExists(atPath: app.appending(path: "Contents/Helpers/Plume Installer.app").path)
            else {
                status = .failed(.local)
                return
            }
            guard UpdateManifest.installed(app, home: UpdateManifest.home) else {
                status = .failed(.location)
                return
            }
            if checked == nil { restoreWarning(app) }
            let last = UserDefaults.standard.integer(forKey: Self.attempted)
            unfinished = last > build ? last : nil
            if last > 0 && last <= build { UserDefaults.standard.removeObject(forKey: Self.attempted) }
            // A finished download stays usable while Plume looks for something newer.
            let kept: UpdateManifest? = if case .ready(let update) = status { update } else { nil }
            if kept == nil { status = .checking }
            job = Task(priority: .utility) { [self] in
                defer { job = nil }
                await proxy.load()
                guard !Task.isCancelled, let route = proxy.updateRoute() else {
                    status = await Self.settled(.failed(.policy), keeping: kept, app: app)
                    return
                }
                next = Date.now.addingTimeInterval(6 * 3600)
                let revision = proxy.revision
                let token = proxy.addObserver { [weak self] in self?.job?.cancel() }
                defer { proxy.removeObserver(token) }
                let result: Status
                do {
                    result = try await stage(app: app, current: build, route: route)
                } catch let issue as Issue {
                    result = .failed(issue)
                } catch URLError.dataLengthExceedsMaximum {
                    result = .failed(.verification)
                } catch is URLError {
                    result = .failed(.network)
                } catch {
                    result = .failed(.storage)
                }
                guard !Task.isCancelled, proxy.revision == revision, Self.permitted(proxy) else {
                    status = await Self.settled(.failed(.policy), keeping: kept, app: app)
                    next = .distantPast
                    return
                }
                status = await Self.settled(result, keeping: kept, app: app)
            }
        #endif
    }

    /// Where a verified download waits for the installer.
    nonisolated static var folder: URL { .cachesDirectory.appending(path: "PlumeUpdate") }

    /// Decides what a failed check means for a download that was already finished.
    ///
    /// - Parameters:
    ///   - result: What the check found.
    ///   - kept: The finished download, or nil when there was none.
    ///   - app: The running app, which holds the keys.
    ///   - folder: Where the download waits. Tests supply their own.
    /// - Returns: The finished download again, if its files are still there and still match.
    @concurrent static func settled(
        _ result: Status, keeping kept: UpdateManifest?, app: URL, folder: URL = BrowserUpdates.folder
    ) async -> Status {
        guard case .failed = result, let kept, let keys = try? UpdateKeys(app: app),
            let feed = try? Data(contentsOf: folder.appending(path: "latest.json")),
            UpdateManifest.authenticated(feed, keys: keys) == kept,
            (try? kept.matches(folder.appending(path: "Plume.zip"))) == true
        else { return result }
        return .ready(kept)
    }

    @concurrent private func stage(app: URL, current: Int, route: [ProxyConfiguration]) async throws -> Status {
        guard let keys = try? UpdateKeys(app: app) else { throw Issue.verification }
        let folder = Self.folder
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let feed = folder.appending(path: "latest.json")
        let archive = folder.appending(path: "Plume.zip")
        let incoming = folder.appending(path: UUID().uuidString)
        let download = folder.appending(path: UUID().uuidString)
        defer { for file in [incoming, download] { try? files.removeItem(at: file) } }
        // An earlier check that never ended can have left a part of a download.
        for name in try files.contentsOfDirectory(atPath: folder.path) where UUID(uuidString: name) != nil {
            try? files.removeItem(at: folder.appending(path: name))
        }
        // This small file is worth any connection, because it says whether an update can’t wait for a better one.
        try await UpdateTransport.fetch(
            "latest/download/latest.json", to: incoming, limit: 16384, route: route, expensive: true)
        let data = try Data(contentsOf: incoming)
        guard let update = UpdateManifest.authenticated(data, keys: keys), update.build >= current else {
            throw Issue.verification
        }
        try await accept(update, data: data, keys: keys, app: app)
        guard update.build > current else { return .current }
        try Task.checkCancellation()
        // An interrupted handoff can leave an intact archive. Never trust it without rechecking its digest.
        if files.fileExists(atPath: archive.path) {
            await show(.verifying(update))
            if archive.resolvingSymlinksInPath().path == archive.path,
                try archive.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
                try update.matches(archive)
            {
                try data.write(to: feed, options: .atomic)
                return .ready(update)
            }
        }
        try Task.checkCancellation()
        await show(.downloading(update, 0))
        try await UpdateTransport.fetch(
            "download/build-\(update.build)/Plume.zip", to: download, limit: update.bytes, route: route,
            expensive: update.critical(for: current)
        ) { percent in
            await self.show(.downloading(update, percent))
        }
        await show(.verifying(update))
        guard try update.matches(download) else { throw Issue.verification }
        try Task.checkCancellation()
        // Only now does an older finished download give way. This also finds a link that leads nowhere.
        if (try? files.attributesOfItem(atPath: archive.path)) != nil { try files.removeItem(at: archive) }
        try files.moveItem(at: download, to: archive)
        try data.write(to: feed, options: .atomic)
        return .ready(update)
    }

    private func show(_ phase: Status) {
        // A finished download stays offered until a newer one can take its place.
        if !Task.isCancelled, !ready { status = phase }
    }

    /// Cancels an incomplete download.
    ///
    /// After confirmed quit the helper acknowledges launch before waiting for exit.
    func finish() async {
        job?.cancel()
        #if !DEBUG
            guard case .ready(let update) = status else { return }
            UserDefaults.standard.set(update.build, forKey: Self.attempted)
            let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/Plume Installer.app")
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.addsToRecentItems = false
            do {
                // Sandboxed callers cannot pass launch arguments. Replace any abandoned request even on ordinary quit.
                let request = UpdateManifest.Restart(build: update.build, digest: update.digest, created: .now)
                let preference = requestedRestart == update ? try JSONEncoder().encode(request) : Data("null".utf8)
                try preference.write(to: Self.folder.appending(path: "restart.json"), options: .atomic)
                _ = try await NSWorkspace.shared.openApplication(at: helper, configuration: config)
            } catch {
                // Keep the attempted build for About on the next launch, even if Launch Services refused the request.
                unfinished = update.build
            }
        #endif
    }
}
