import AppKit
import Foundation
import Network
import Observation

/// Keeps update traffic separate from browser sessions and rejects unexpected redirect destinations.
nonisolated final class UpdateTransport: NSObject, URLSessionDownloadDelegate {
    private let limit: Int
    private let destination: URL
    private let events: AsyncThrowingStream<Int, Error>.Continuation

    private init(limit: Int, destination: URL, events: AsyncThrowingStream<Int, Error>.Continuation) {
        self.limit = limit
        self.destination = destination
        self.events = events
    }

    /// Accepts GitHub's release redirect and its asset CDN only.
    static func allowed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.port == nil, url.user == nil, url.password == nil,
            url.fragment == nil
        else { return false }
        switch url.host() {
        case "github.com": return url.path().hasPrefix("/ColeMacGrath/Plume/releases/download/")
        case "release-assets.githubusercontent.com": return url.path().hasPrefix("/github-production-release-asset/")
        default: return false
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(request.url.map(Self.allowed) == true ? request : nil)
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        do {
            guard let http = downloadTask.response as? HTTPURLResponse, http.statusCode == 200,
                let final = http.url, Self.allowed(final),
                let size = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                size > 0, size <= limit
            else { throw URLError(.badServerResponse) }
            // URLSession reclaims this file when the delegate returns.
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            events.finish(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        events.finish(throwing: error)
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesWritten <= limit, totalBytesExpectedToWrite <= limit else {
            events.finish(throwing: URLError(.dataLengthExceedsMaximum))
            downloadTask.cancel()
            return
        }
        // Use the signed length even if the server omits Content-Length. Publish at most 100 changes.
        guard limit > 0, bytesWritten > 0, totalBytesWritten >= bytesWritten else { return }
        let percent = totalBytesWritten * 100 / Int64(limit)
        if percent > (totalBytesWritten - bytesWritten) * 100 / Int64(limit) {
            events.yield(Int(percent))
        }
    }

    /// Downloads one fixed release asset without storing credentials, cookies or shared caches.
    ///
    /// - Throws: A transport or file error, including unexpected redirects, response status or size.
    static func fetch(
        _ suffix: String, to destination: URL, limit: Int, route: [ProxyConfiguration],
        progress: @Sendable (Int) async -> Void = { _ in }
    ) async throws {
        guard let url = URL(string: "https://github.com/ColeMacGrath/Plume/releases/" + suffix) else {
            throw URLError(.badURL)
        }
        let config = URLSessionConfiguration.ephemeral
        config.proxyConfigurations = route
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        config.allowsExpensiveNetworkAccess = false
        config.allowsConstrainedNetworkAccess = false
        config.timeoutIntervalForResource = 900
        try await download(url, to: destination, limit: limit, configuration: config, progress: progress)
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
        guard (1...536870912).contains(limit),
            url.absoluteString == "https://github.com/ColeMacGrath/Plume/releases/latest/download/latest.json"
                || allowed(url)
        else { throw URLError(.badURL) }
        try Task.checkCancellation()
        let (stream, events) = AsyncThrowingStream<Int, Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let delegate = UpdateTransport(limit: limit, destination: destination, events: events)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        session.downloadTask(with: request).resume()
        for try await percent in stream { await progress(percent) }
        try Task.checkCancellation()
    }
}

/// One check shared by launch, activation and About, independent of the lifetime of any window.
@Observable final class BrowserUpdates {
    /// Public-facing phases contain only authenticated metadata and local status.
    nonisolated enum Status: Equatable {
        /// The feed or local setup is being checked.
        case checking
        /// The signed build matches this copy.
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
    private static let advisoryKey = "update.signedChromiumAdvisory"
    private static let dateKey = "update.lastVerified"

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
        if let data = defaults.data(forKey: Self.advisoryKey), let keys = try? UpdateKeys(app: app),
            let signed = UpdateManifest.authenticated(data, keys: keys)
        {
            chromiumWarning = Self.decision(signed, app: app) == true
        }
    }

    private func accept(_ update: UpdateManifest, data: Data, keys: UpdateKeys, app: URL) throws {
        try Task.checkCancellation()
        let defaults = UserDefaults.standard
        if let prior = defaults.data(forKey: Self.advisoryKey),
            let old = UpdateManifest.authenticated(prior, keys: keys)
        {
            guard update.build >= old.build,
                update.build != old.build || update == old
            else { throw Issue.verification }
        }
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
        if case .ready = status { return }
        #if DEBUG
            let ready = CommandLine.arguments.contains("-uitest-update-ready")
            if ready || CommandLine.arguments.contains("-uitest-update-progress") {
                let sample = UpdateManifest(
                    product: "offline", build: 1234, bytes: 100, digest: Data(), revision: "", version: "0.1.1000")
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
            status = .checking
            job = Task(priority: .utility) { [self] in
                defer { job = nil }
                await proxy.load()
                guard !Task.isCancelled, let route = proxy.updateRoute() else {
                    status = .failed(.policy)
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
                    status = .failed(.policy)
                    next = .distantPast
                    return
                }
                status = result
            }
        #endif
    }

    @concurrent private func stage(app: URL, current: Int, route: [ProxyConfiguration]) async throws -> Status {
        guard let keys = try? UpdateKeys(app: app) else { throw Issue.verification }
        let folder = URL.cachesDirectory.appending(path: "PlumeUpdate")
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let feed = folder.appending(path: "latest.json")
        let archive = folder.appending(path: "Plume.zip")
        let incoming = folder.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: incoming) }
        try await UpdateTransport.fetch("latest/download/latest.json", to: incoming, limit: 16384, route: route)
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
            try files.removeItem(at: archive)
        }
        try Task.checkCancellation()
        await show(.downloading(update, 0))
        try await UpdateTransport.fetch(
            "download/build-\(update.build)/Plume.zip", to: archive, limit: update.bytes, route: route
        ) { percent in
            await self.show(.downloading(update, percent))
        }
        await show(.verifying(update))
        guard try update.matches(archive) else {
            try? files.removeItem(at: archive)
            throw Issue.verification
        }
        try data.write(to: feed, options: .atomic)
        return .ready(update)
    }

    private func show(_ phase: Status) {
        if !Task.isCancelled { status = phase }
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
                _ = try await NSWorkspace.shared.openApplication(at: helper, configuration: config)
            } catch {
                // Keep the attempted build for About on the next launch, even if Launch Services refused the request.
                unfinished = update.build
            }
        #endif
    }
}
