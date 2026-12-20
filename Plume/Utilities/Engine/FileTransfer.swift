import Foundation
import WebKit

/// The owner of a space's active downloads.
protocol TransferReceiver: AnyObject {
    /// Accepts a download that WebKit attributes to a person.
    ///
    /// - Parameter transfer: The transport for one resource.
    func receive(_ transfer: any FileTransfer)
}

/// Decisions and terminal events for one file.
protocol TransferObserver: AnyObject {
    /// Prepares an unused file destination in an existing directory.
    ///
    /// - Parameters:
    ///   - name: An untrusted suggestion from the server.
    ///   - mime: The server's content type.
    /// - Returns: The destination or nil to decline.
    func destination(name: String, mime: String?) async -> URL?

    /// Reports a failure and any opaque restart information.
    ///
    /// - Parameter data: Resume data supplied by the system.
    func failed(resume data: Data?)

    /// Reports that the system has finished writing the file.
    func finished()
}

/// One user-initiated transfer in the initiating website data store.
protocol FileTransfer: AnyObject {
    /// Whether WebKit attributed the request to the user.
    var initiated: Bool { get }
    /// The original checked address.
    var source: WebAddress { get }
    /// The current fraction or nil for an indeterminate transfer.
    var fraction: Double? { get }
    /// Whether the originating page can still start a replacement attempt.
    var supportsRestart: Bool { get }
    /// Whether this transport can suspend an ongoing attempt.
    var supportsPause: Bool { get }
    /// Whether a new transfer can still be requested from the original tab.
    var canDownloadAgain: Bool { get }

    /// Starts a separate transfer of the same HTTPS resource on the original page.
    ///
    /// - Parameter receiver: The initiating space’s current download list.
    /// - Returns: True when that list accepted a new transfer.
    func downloadAgain(into receiver: any TransferReceiver) async -> Bool

    /// Releases any retained permission to start a fresh transfer when this row is forgotten.
    func invalidateDownloadAgain()

    /// Total bytes received in the current attempt, or nil when unavailable.
    var receivedBytes: Int64? { get }
    /// The owner receiving terminal events and destination requests.
    var observer: (any TransferObserver)? { get set }

    /// Stops the current attempt.
    ///
    /// - Returns: Resume information when available.
    func pause() async -> Data?

    /// Cancels the attempt without retaining resume information.
    ///
    /// - Returns: Whether the transport has stopped writing to its destination.
    func cancel() async -> Bool

    /// Starts a fresh request or resumes the same resource.
    ///
    /// - Parameter data: Resume information, or nil for a fresh GET.
    /// - Returns: False when the originating page is no longer available.
    func restart(using data: Data?) async -> Bool
}

extension FileTransfer {
    func invalidateDownloadAgain() {}
}

/// The WebKit transport for a single checked HTTPS download.
final class WebTransfer: NSObject, FileTransfer, WKDownloadDelegate {
    let source: WebAddress
    let initiated: Bool
    weak var observer: (any TransferObserver)?
    private weak var view: WKWebView?
    private var active: WKDownload?

    /// Binds an initial, user-initiated GET to its original view.
    ///
    /// - Parameters:
    ///   - download: The newly created WebKit download.
    ///   - view: The originating web view.
    convenience init?(_ download: WKDownload, in view: WKWebView) {
        guard download.webView === view,
            let address = TransferPolicy.accepted(
                download.originalRequest, initiated: download.isUserInitiated,
                main: download.originatingFrame.isMainFrame)
        else { return nil }
        self.init(download, source: address, in: view)
    }

    private init(_ download: WKDownload, source: WebAddress, in view: WKWebView) {
        self.source = source
        initiated = true
        self.view = view
        active = download
        super.init()
        download.delegate = self
    }

    var fraction: Double? {
        guard let progress = active?.progress, !progress.isIndeterminate else { return nil }
        return progress.fractionCompleted
    }

    var supportsRestart: Bool { view != nil }
    var supportsPause: Bool { supportsRestart }

    private var owner: (any TransferReceiver)? {
        guard let view, let page = view.navigationDelegate as? WebKitPage else { return nil }
        return page.downloadOwner(for: view)
    }

    var canDownloadAgain: Bool { active == nil && owner != nil }

    func invalidateDownloadAgain() {
        if active == nil { view = nil }
    }

    func downloadAgain(into receiver: any TransferReceiver) async -> Bool {
        guard let view, active == nil, owner === receiver, !Task.isCancelled else { return false }
        // Repeat only the original checked GET. Never copy renderer headers or replace a completed file.
        let download = await view.startDownload(using: URLRequest(url: source.url))
        guard !Task.isCancelled, owner === receiver, download.webView === view,
            TransferPolicy.address(download.originalRequest) == source
        else {
            _ = await download.cancel()
            return false
        }
        let fresh = WebTransfer(download, source: source, in: view)
        receiver.receive(fresh)
        guard fresh.observer != nil else {
            _ = await download.cancel()
            return false
        }
        return true
    }
    var receivedBytes: Int64? { active?.progress.completedUnitCount }

    func pause() async -> Data? {
        guard let download = active else { return nil }
        active = nil
        return await download.cancel()
    }

    func cancel() async -> Bool {
        _ = await pause()
        return true
    }

    func restart(using data: Data?) async -> Bool {
        guard active == nil, let view else { return false }
        let download: WKDownload
        if let data {
            download = await view.resumeDownload(fromResumeData: data)
        } else {
            download = await view.startDownload(using: URLRequest(url: source.url))
        }
        active = download
        download.delegate = self
        return true
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async
        -> URL?
    {
        guard download === active, let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
            NavigationPolicy.allows(response.url, mainFrame: true, allowsLocal: false)
        else {
            fail(download)
            return nil
        }
        let destination = await observer?.destination(name: suggestedFilename, mime: response.mimeType)
        guard download === active else { return nil }
        if destination == nil { fail(download) }
        return destination
    }

    func download(
        _ download: WKDownload, decidedPolicyForHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> WKDownload.RedirectPolicy {
        guard download === active, TransferPolicy.address(request) != nil
        else {
            fail(download)
            return .cancel
        }
        return .allow
    }

    private func fail(_ download: WKDownload) {
        guard active === download else { return }
        active = nil
        observer?.failed(resume: nil)
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        guard active === download else { return }
        active = nil
        observer?.failed(resume: resumeData)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard active === download else { return }
        active = nil
        observer?.finished()
    }
}
