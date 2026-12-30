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
    /// Whether a completed PDF may be opened automatically.
    var allowsAutomaticOpen: Bool { get }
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
    var allowsAutomaticOpen: Bool { true }
    func invalidateDownloadAgain() {}
}

/// The WebKit transport for a single checked HTTPS download.
final class WebTransfer: NSObject, FileTransfer, WKDownloadDelegate {
    let source: WebAddress
    let initiated: Bool
    let allowsAutomaticOpen: Bool
    private let generatedRequest: TransferPolicy.GeneratedRequest?
    private var admission: ((WebTransfer, String, String?) async -> Bool)?
    private var releaseAdmission: (() -> Void)?
    weak var observer: (any TransferObserver)?
    private weak var view: WKWebView?
    private var active: WKDownload?
    private weak var routing: ProxyController?
    private var token: UUID?
    private var revision: UInt64?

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

    /// Binds a native menu download to the exact GET approved in its originating view.
    convenience init?(_ download: WKDownload, menuTarget: WebAddress, in view: WKWebView) {
        guard download.webView === view, TransferPolicy.address(download.originalRequest) == menuTarget else {
            return nil
        }
        self.init(download, source: menuTarget, in: view)
    }

    /// Binds a generated transfer to its originating document and delayed native approval.
    convenience init?(
        _ download: WKDownload, request: TransferPolicy.GeneratedRequest, in view: WKWebView,
        admission: @escaping (WebTransfer, String, String?) async -> Bool, release: @escaping () -> Void
    ) {
        guard download.webView === view, download.originatingFrame.isMainFrame,
            request.matches(download.originalRequest)
        else { return nil }
        self.init(download, source: request.source, in: view, generatedRequest: request)
        self.admission = admission
        releaseAdmission = release
    }

    private init(
        _ download: WKDownload, source: WebAddress, in view: WKWebView,
        generatedRequest: TransferPolicy.GeneratedRequest? = nil
    ) {
        self.source = source
        self.generatedRequest = generatedRequest
        initiated = true
        allowsAutomaticOpen = generatedRequest == nil
        self.view = view
        active = download
        super.init()
        routing = (view.navigationDelegate as? WebKitPage)?.status.proxyController
        revision = routing?.revision
        token = routing?.addObserver { [weak self] in
            guard let self, let download = self.active else { return }
            download.cancel(nil)
            self.fail(download)
        }
        download.delegate = self
    }

    isolated deinit {
        if let token { routing?.removeObserver(token) }
    }

    var fraction: Double? {
        guard let progress = active?.progress, !progress.isIndeterminate else { return nil }
        return progress.fractionCompleted
    }

    var supportsRestart: Bool { generatedRequest == nil && view != nil }
    var supportsPause: Bool { supportsRestart }

    private var owner: (any TransferReceiver)? {
        guard let view, let page = view.navigationDelegate as? WebKitPage else { return nil }
        return page.downloadOwner(for: view)
    }

    private func permitted(_ url: URL) -> Bool {
        guard let page = view?.navigationDelegate as? WebKitPage else { return false }
        return page.allowsDownload(url)
    }

    var canDownloadAgain: Bool { generatedRequest == nil && active == nil && owner != nil }

    func invalidateDownloadAgain() {
        if active == nil { view = nil }
    }

    func downloadAgain(into receiver: any TransferReceiver) async -> Bool {
        guard generatedRequest == nil, let view, active == nil, owner === receiver, permitted(source.url),
            !Task.isCancelled
        else {
            return false
        }
        // Repeat only the original checked GET. Never copy renderer headers or replace a completed file.
        let version = routing?.revision
        let download = await view.startDownload(using: URLRequest(url: source.url))
        guard !Task.isCancelled, version == routing?.revision, permitted(source.url), owner === receiver,
            download.webView === view,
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
        finishAdmission()
        let data = await download.cancel()
        return generatedRequest == nil ? data : nil
    }

    func cancel() async -> Bool {
        _ = await pause()
        return true
    }

    func restart(using data: Data?) async -> Bool {
        guard generatedRequest == nil, active == nil, let view, owner != nil, permitted(source.url) else {
            return false
        }
        let version = routing?.revision
        let download: WKDownload
        if let data {
            guard revision == version else { return false }
            download = await view.resumeDownload(fromResumeData: data)
        } else {
            download = await view.startDownload(using: URLRequest(url: source.url))
        }
        // WebKit reports no request for a continued download. Its data comes only from this transfer’s own checked GET.
        let isKnown =
            data != nil && download.originalRequest == nil
            || TransferPolicy.address(download.originalRequest) == source
        guard !Task.isCancelled, version == routing?.revision, permitted(source.url),
            owner != nil, download.webView === view, isKnown
        else {
            _ = await download.cancel()
            return false
        }
        revision = version
        active = download
        download.delegate = self
        return true
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async
        -> URL?
    {
        guard download === active, acceptableResponse(response) else {
            fail(download)
            return nil
        }
        if let admission {
            self.admission = nil
            let accepted = await admission(self, suggestedFilename, response.mimeType)
            finishAdmission()
            guard accepted, download === active else {
                fail(download)
                return nil
            }
        }
        let destination = await observer?.destination(name: suggestedFilename, mime: response.mimeType)
        guard download === active else { return nil }
        if destination == nil { fail(download) }
        return destination
    }

    private func acceptableResponse(_ response: URLResponse) -> Bool {
        if let generatedRequest, generatedRequest.url.scheme?.lowercased() == "blob" {
            return response.url == generatedRequest.url
        }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
            NavigationPolicy.allows(response.url, mainFrame: true, allowsLocal: false)
        else { return false }
        if let generatedRequest, generatedRequest.method == "POST" {
            guard let url = response.url, let address = WebAddress(url) else { return false }
            return DeviceRequest.authority(address) == DeviceRequest.authority(generatedRequest.source)
        }
        return true
    }

    private func finishAdmission() {
        admission = nil
        let release = releaseAdmission
        releaseAdmission = nil
        release?()
    }

    func download(
        _ download: WKDownload, decidedPolicyForHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> WKDownload.RedirectPolicy {
        guard download === active, let address = TransferPolicy.address(request), permitted(address.url),
            generatedRequest?.url.scheme?.lowercased() != "blob",
            generatedRequest?.method != "POST"
                || generatedRequest.map({ DeviceRequest.authority(address) == DeviceRequest.authority($0.source) })
                    == true
        else {
            fail(download)
            return .cancel
        }
        return .allow
    }

    private func fail(_ download: WKDownload) {
        guard active === download else { return }
        active = nil
        finishAdmission()
        observer?.failed(resume: nil)
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        guard active === download else { return }
        active = nil
        finishAdmission()
        observer?.failed(resume: generatedRequest == nil ? resumeData : nil)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard active === download else { return }
        active = nil
        finishAdmission()
        observer?.finished()
    }
}
