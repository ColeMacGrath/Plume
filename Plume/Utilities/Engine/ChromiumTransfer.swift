import Foundation

/// A Chromium HTTPS GET bound to one page and one CEF download identifier.
///
/// Plume chooses the destination and independently checks quarantine on completion.
final class ChromiumTransfer: FileTransfer {
    let source: WebAddress
    let initiated = true
    weak var observer: (any TransferObserver)?
    /// CEF's bounded progress, absent for unknown lengths.
    var percent: Int64?
    var fraction: Double? { percent.map { Double($0) / 100 } }
    private let page: String
    private let id: Int64
    private var active = true
    private var preparation: Task<Void, Never>?

    /// Binds a validated source to its original page and transfer.
    ///
    /// - Parameters:
    ///   - source: The HTTPS GET accepted by CEF.
    ///   - page: The initiating page identifier.
    ///   - id: The CEF download identifier.
    init(source: WebAddress, page: String, id: Int64) {
        self.source = source
        self.page = page
        self.id = id
    }

    /// Requests a fresh destination from the space's download owner.
    ///
    /// - Parameters:
    ///   - name: Untrusted filename suggestion.
    ///   - mime: Untrusted response type.
    func begin(name: String, mime: String) {
        preparation = Task { [weak self] in
            guard let self, active else { return }
            let url = await observer?.destination(name: name, mime: mime)
            guard active, !Task.isCancelled else { return }
            guard let url, url.isFileURL else {
                cancel()
                end(success: false)
                return
            }
            ChromiumEngine.shared.send("destination", page: page) {
                $0["id"] = id
                $0["path"] = url.path(percentEncoded: false)
            }
        }
    }

    /// Delivers one terminal result and cancels unfinished setup.
    ///
    /// - Parameter success: Whether CEF completed the expected destination.
    func end(success: Bool) {
        guard active else { return }
        active = false
        preparation?.cancel()
        preparation = nil
        if success { observer?.finished() } else { observer?.failed(resume: nil) }
    }

    private func cancel() {
        ChromiumEngine.shared.send("cancelDownload", page: page) { $0["id"] = id }
    }

    func pause() async -> Data? {
        if active {
            cancel()
            end(success: false)
        }
        return nil
    }

    func restart(using data: Data?) async -> Bool { false }
}
