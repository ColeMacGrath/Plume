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
    init?(_ download: WKDownload, in view: WKWebView) {
        guard download.webView === view,
            let address = TransferPolicy.accepted(
                download.originalRequest, initiated: download.isUserInitiated,
                main: download.originatingFrame.isMainFrame)
        else { return nil }
        source = address
        initiated = download.isUserInitiated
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
