import Foundation
import Observation

/// The in-memory download list for one ordinary space.
@Observable final class DownloadsModel: TransferReceiver {
    /// Accepted transfers, most recent first.
    private(set) var items: [DownloadItem] = []
    private let files: any DownloadStorage
    private let tick: () async throws -> Void
    private let open: (URL) async throws -> Void

    /// Creates a list with replaceable storage and PDF presentation for tests.
    ///
    /// - Parameters:
    ///   - tick: Suspends until the next progress sample.
    ///   - files: A destination inside the sandbox.
    ///   - open: Opens only a completed, quarantined PDF.
    init(
        tick: @escaping () async throws -> Void = { try await Task.sleep(for: .milliseconds(100)) },
        files: any DownloadStorage = DownloadFiles(
            root: URL.applicationSupportDirectory.appending(path: "Downloads", directoryHint: .isDirectory)),
        open: @escaping (URL) async throws -> Void = DownloadFiles.preview
    ) {
        self.files = files
        self.open = open
        self.tick = tick
    }

    func receive(_ transfer: any FileTransfer) {
        guard transfer.initiated, transfer.source.url.scheme?.lowercased() == "https" else { return }
        items.insert(DownloadItem(transfer, files: files, tick: tick, open: open), at: 0)
    }
}

/// A single transfer with bounded progress and a separate verification phase.
@Observable final class DownloadItem: TransferObserver, Identifiable {
    /// What the browser can do with this transfer.
    enum Phase: Equatable {
        /// The system is writing the destination.
        case running
        /// Waiting for cancellation data.
        case pausing
        /// Resume is available.
        case paused
        /// Waiting for a replacement transport.
        case restarting
        /// The file is complete but has not passed quarantine checks.
        case checking
        /// A completed file safe to reveal in Finder.
        case saved(URL)
        /// A saved PDF that Preview could not open.
        case previewFailed(URL)
        /// The file could not be saved or verified.
        case failed
    }

    /// Whether the system refused removal of an unverified file.
    private(set) var cleanupFailed = false
    /// The original server, never a suggested label.
    let site: String
    /// Current transfer state.
    private(set) var phase = Phase.running
    /// The latest sampled fraction, or nil when unknown.
    private(set) var progress: Double?
    /// Whether the server provided information to continue the partial file.
    var canResume: Bool { resumeData != nil && (phase == .paused || phase == .failed) }
    private let transfer: any FileTransfer
    private let files: any DownloadStorage
    private let tick: () async throws -> Void
    private let open: (URL) async throws -> Void
    private var target: URL?
    private var resumeData: Data?
    private var attempt = UUID()
    @ObservationIgnored private var sampling: Task<Void, Never>?
    @ObservationIgnored private var checking: Task<Void, Never>?

    /// Starts observing a transfer already accepted by the browser.
    ///
    /// - Parameters:
    ///   - transfer: The transport for this item.
    ///   - files: The folder and quarantine service.
    ///   - tick: Suspends until the next progress sample.
    ///   - open: The PDF viewer.
    init(
        _ transfer: any FileTransfer, files: any DownloadStorage, tick: @escaping () async throws -> Void,
        open: @escaping (URL) async throws -> Void
    ) {
        self.transfer = transfer
        self.files = files
        self.open = open
        self.tick = tick
        site = transfer.source.authority
        transfer.observer = self
        sample()
    }

    private func sample() {
        sampling?.cancel()
        sampling = Task { [weak self, tick] in
            while !Task.isCancelled, self?.phase == .running {
                if let value = self?.transfer.fraction, value.isFinite, (0...1).contains(value) {
                    self?.progress = value
                } else {
                    self?.progress = nil
                }
                do { try await tick() } catch { return }
            }
        }
    }

    func destination(name: String, mime: String?) async -> URL? {
        let id = attempt
        guard phase == .running else { return nil }
        do {
            let url = try await files.prepare(name, mime: mime)
            guard id == attempt, phase == .running else { return nil }
            target = url
            return url
        } catch {
            if id == attempt { failed(resume: nil) }
            return nil
        }
    }

    /// Pauses a transfer if the server supports it, otherwise leaves a retryable failure.
    func pause() async {
        guard phase == .running else { return }
        phase = .pausing
        sampling?.cancel()
        resumeData = await transfer.pause()
        phase = resumeData == nil ? .failed : .paused
    }

    /// Continues the partial file when resume information exists.
    func resume() async {
        guard canResume else { return }
        await start(resumeData)
    }

    /// Starts over with a fresh destination after failure or pause.
    func retry() async {
        guard phase == .failed || phase == .paused else { return }
        await start(nil)
    }

    private func start(_ data: Data?) async {
        phase = .restarting
        attempt = UUID()
        guard await transfer.restart(using: data) else {
            phase = .failed
            return
        }
        if data == nil {
            target = nil
            progress = nil
        }
        resumeData = nil
        phase = .running
        sample()
    }

    func failed(resume data: Data?) {
        guard phase == .running else { return }
        sampling?.cancel()
        resumeData = data
        phase = .failed
    }

    func finished() {
        guard phase == .running else { return }
        sampling?.cancel()
        guard let target else {
            failed(resume: nil)
            return
        }
        phase = .checking
        checking = Task { [weak self, files] in
            do {
                let pdf = try await files.seal(target)
                guard let self, !Task.isCancelled else { return }
                progress = 1
                if pdf && transfer.initiated {
                    do { try await open(target) } catch {
                        phase = .previewFailed(target)
                        return
                    }
                }
                phase = .saved(target)
            } catch {
                do { try await files.discard(target) } catch {
                    self?.cleanupFailed = true
                }
                self?.phase = .failed
            }
        }
    }

    deinit {
        sampling?.cancel()
        checking?.cancel()
    }
}
