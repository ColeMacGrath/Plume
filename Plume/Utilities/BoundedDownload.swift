import Foundation
import Network

/// Downloads one file with a size limit and rejects redirects outside its caller’s own list.
nonisolated final class BoundedDownload: NSObject, URLSessionDownloadDelegate {
    private let limit: Int
    private let destination: URL
    private let allowed: @Sendable (URL) -> Bool
    private let events: AsyncThrowingStream<Int, Error>.Continuation

    private init(
        limit: Int, destination: URL, allowed: @escaping @Sendable (URL) -> Bool,
        events: AsyncThrowingStream<Int, Error>.Continuation
    ) {
        self.limit = limit
        self.destination = destination
        self.allowed = allowed
        self.events = events
    }

    /// Whether an address is HTTPS without a port or a sign-in.
    ///
    /// - Parameter url: A requested or redirected address.
    /// - Returns: False for any other scheme and for addresses that carry credentials.
    static func plain(_ url: URL) -> Bool {
        url.scheme == "https" && url.port == nil && url.user() == nil && url.password() == nil
    }

    /// Creates a session policy that shares nothing with browsing.
    ///
    /// - Parameter route: The proxies this traffic must use, or an empty list for the system connection.
    /// - Returns: A policy without cookies, credentials or caches.
    static func configuration(_ route: [ProxyConfiguration]) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.proxyConfigurations = route
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        config.allowsExpensiveNetworkAccess = false
        config.allowsConstrainedNetworkAccess = false
        config.timeoutIntervalForResource = 900
        return config
    }

    /// Downloads to a new file and reports the latest whole percentage of the limit.
    ///
    /// - Parameters:
    ///   - url: The first address, already checked by the caller.
    ///   - destination: A file that doesn’t exist yet.
    ///   - limit: The most bytes accepted, or the exact size when it is known.
    ///   - configuration: The session policy. Tests supply an offline protocol.
    ///   - allowed: Decides every redirect and the final address.
    ///   - progress: Receives percentages from 1 to 100, skipping those that arrive too quickly.
    /// - Throws: On cancellation, denied redirects, invalid responses or a failed file move.
    static func fetch(
        _ url: URL, to destination: URL, limit: Int, configuration: URLSessionConfiguration,
        allowed: @escaping @Sendable (URL) -> Bool, progress: @Sendable (Int) async -> Void
    ) async throws {
        guard (1...536_870_912).contains(limit) else { throw URLError(.badURL) }
        try Task.checkCancellation()
        let (stream, events) = AsyncThrowingStream<Int, Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let delegate = BoundedDownload(limit: limit, destination: destination, allowed: allowed, events: events)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        session.downloadTask(with: request).resume()
        for try await percent in stream { await progress(percent) }
        try Task.checkCancellation()
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(request.url.map(allowed) == true ? request : nil)
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        do {
            guard let http = downloadTask.response as? HTTPURLResponse, http.statusCode == 200,
                let final = http.url, allowed(final),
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
        // Use the known length even if the server omits Content-Length. Publish at most 100 changes.
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : Int64(limit)
        guard total > 0, bytesWritten > 0, totalBytesWritten >= bytesWritten else { return }
        let percent = totalBytesWritten * 100 / total
        if percent > (totalBytesWritten - bytesWritten) * 100 / total {
            events.yield(Int(percent))
        }
    }
}
