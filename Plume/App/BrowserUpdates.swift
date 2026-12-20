import AppKit
import Foundation

/// Keeps update traffic separate from browser sessions and rejects unexpected redirect destinations.
nonisolated final class UpdateTransport: NSObject, URLSessionDownloadDelegate {
    private let limit: Int

    /// Limits the response before accepting downloaded bytes.
    init(limit: Int) {
        self.limit = limit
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
    ) {}

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten > limit || totalBytesExpectedToWrite > limit { downloadTask.cancel() }
    }

    /// Downloads one fixed release asset without storing credentials, cookies or shared caches.
    ///
    /// - Throws: A transport or file error, including unexpected redirects, response status or size.
    func fetch(_ suffix: String, to destination: URL) async throws {
        guard let url = URL(string: "https://github.com/ColeMacGrath/Plume/releases/" + suffix) else {
            throw URLError(.badURL)
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        config.allowsExpensiveNetworkAccess = false
        config.allowsConstrainedNetworkAccess = false
        config.timeoutIntervalForResource = 900
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (file, response) = try await session.download(for: request, delegate: self)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
            let final = http.url, Self.allowed(final),
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
            size > 0, size <= limit
        else { throw URLError(.badServerResponse) }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: file, to: destination)
    }
}

/// Checks on activation and hands a verified download to the installer only after quit is confirmed.
final class BrowserUpdates {
    private var job: Task<Void, Never>?
    private var ready = false
    private var next = Date.distantPast

    /// Defers all traffic while policy is unknown or a custom route could apply.
    static func permitted(_ proxy: ProxyController) -> Bool {
        proxy.ready && !proxy.busy && !proxy.lockedOut && !proxy.saveFailed && proxy.configuration == .empty
    }

    /// Runs at most once every six hours in this process, without a repeating timer.
    func check(_ proxy: ProxyController) {
        #if !DEBUG
            guard job == nil, !ready, Date.now >= next, Bundle.main.bundleIdentifier == "com.moisesCordova.Plume",
                Bundle.main.url(forResource: "UpdateKeys", withExtension: "json") != nil,
                UpdateManifest.installed(Bundle.main.bundleURL, home: UpdateManifest.home),
                let version = Bundle.main.infoDictionary?["CFBundleVersion"] as? String, let build = Int(version)
            else { return }
            job = Task(priority: .utility) { [self] in
                defer { job = nil }
                await proxy.load()
                guard Self.permitted(proxy) else { return }
                next = Date.now.addingTimeInterval(6 * 3600)
                let revision = proxy.revision
                let token = proxy.addObserver { [weak self] in self?.job?.cancel() }
                defer { proxy.removeObserver(token) }
                do {
                    try await Self.stage(app: Bundle.main.bundleURL, current: build)
                    ready = !Task.isCancelled && proxy.revision == revision && Self.permitted(proxy)
                } catch {
                    ready = false
                }
            }
        #endif
    }

    @concurrent private static func stage(app: URL, current: Int) async throws {
        let keys = try UpdateKeys(app: app)
        let folder = URL.cachesDirectory.appending(path: "PlumeUpdate")
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let feed = folder.appending(path: "latest.json")
        let archive = folder.appending(path: "Plume.zip")
        for file in [feed, archive] where files.fileExists(atPath: file.path) { try files.removeItem(at: file) }
        do {
            try await UpdateTransport(limit: 16384).fetch("latest/download/latest.json", to: feed)
            guard let update = UpdateManifest.verified(try Data(contentsOf: feed), keys: keys, current: current)
            else { throw URLError(.cannotParseResponse) }
            try await UpdateTransport(limit: update.bytes).fetch(
                "download/build-\(update.build)/Plume.zip", to: archive)
            guard try update.matches(archive) else { throw URLError(.cannotDecodeContentData) }
        } catch {
            try? files.removeItem(at: archive)
            try? files.removeItem(at: feed)
            throw error
        }
    }

    /// Starts the sealed helper in the background without waiting for installation.
    func finish() async {
        job?.cancel()
        guard ready else { return }
        ready = false
        let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/Plume Installer.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: helper, configuration: config)
        } catch {
            next = .distantPast
        }
    }
}
