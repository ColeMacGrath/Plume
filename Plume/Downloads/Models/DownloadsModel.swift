import Foundation
import Observation

/// The download list for an ordinary space or a single private window.
@Observable final class DownloadsModel: TransferReceiver {
    /// Accepted transfers, most recent first.
    private(set) var items: [DownloadItem] = []
    private let files: any DownloadStorage
    private let tick: () async throws -> Void
    private let open: (URL) async throws -> Void

    /// Completed records from earlier launches, presented only in this space.
    private(set) var previous: [DownloadReceipt] = []
    /// Whether references could not be read or saved.
    private(set) var unavailable = false
    /// The optional persistent destination for ordinary Release windows.
    var archive: DownloadArchive? {
        get { privateWindow ? nil : ordinaryArchive }
        set {
            guard !privateWindow else { return }
            ordinaryArchive = newValue
            archived = newValue?.hasRecords == true
        }
    }
    private var ordinaryArchive: DownloadArchive?
    private var archived = false

    /// The popover's five entries, prioritizing unresolved file decisions.
    var recentItems: [DownloadItem] {
        let pending = Array(items.lazy.filter { $0.phase == .review }.prefix(5))
        return pending + items.lazy.filter { $0.phase != .review }.prefix(5 - pending.count)
    }

    /// Whether the sidebar can open any item, including unfinished or cancelled transfers.
    var hasEntries: Bool { !items.isEmpty || !previous.isEmpty || archived }
    /// Whether the list is discarded on window close and never opens a viewer automatically.
    let privateWindow: Bool
    /// Whether quitting could lose an incomplete transfer.
    var unfinished: Bool { items.contains { $0.unfinished } }
    /// Whether an ordinary transfer can keep a quarantined file without asking first.
    @ObservationIgnored var keepFlagged: () -> Bool = { false }

    /// The latest new item, consumed by at most one active window.
    private(set) var arrival: UUID?
    @ObservationIgnored private var animated: UUID?

    /// Claims an arrival animation for the window whose sidebar was visible.
    ///
    /// - Parameter id: The latest incoming event.
    /// - Returns: Whether this window should play it.
    func consume(_ id: UUID) -> Bool {
        guard id == arrival, animated != id else { return false }
        animated = id
        return true
    }

    /// Whether the process has begun its final transfer cleanup.
    private(set) var closing = false

    #if DEBUG
        /// Creates three offline examples without a server, file write or external launch.
        ///
        /// - Returns: An isolated list for the native preview.
        static func example() -> DownloadsModel {
            let model = DownloadsModel()
            if let address = AddressInput.destination("birds.example") {
                let paused = FakeFileTransfer(source: address)
                model.receive(paused)
                paused.observer?.failed(resume: Data([1]))
            }
            if let address = AddressInput.destination("shore.example") {
                let running = FakeFileTransfer(source: address)
                running.value = 0.62
                running.cancellation = Data([1])
                model.receive(running)
            }
            let file = DownloadFiles.directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
                .appending(path: "FieldNotes.download", directoryHint: .notDirectory)
            if let sample = DownloadReceipt(url: file, site: "trail.example", caution: true) {
                model.previous = [sample]
            }
            return model
        }
    #endif

    /// Loads protected references for the downloads window only.
    func restore() async {
        guard let archive else { return }
        do {
            let entries = try await archive.storage.receipts(in: archive.space)
            let live = Set(items.compactMap { $0.receipt?.id })
            archived = !entries.isEmpty
            previous = entries.filter { !live.contains($0.id) }
        } catch { unavailable = true }
    }

    /// Clears stored references without removing any saved files.
    func clear() async {
        if let archive { await archive.storage.clearReceipts(in: archive.space) }
        archived = false
        previous = []
        items.removeAll { !$0.unfinished && ($0.receipt != nil || $0.phase == .discarded) }
        unavailable = false
    }

    /// Cancels unfinished work at quit or private window close and drains file verification.
    func end() async {
        guard !closing else { return }
        closing = true
        for item in items { await item.end() }
        if privateWindow {
            unavailable = items.contains { $0.cleanupFailed }
            items.removeAll()
            previous.removeAll()
            arrival = nil
            animated = nil
        }
    }

    /// Creates a list with replaceable storage and PDF presentation for tests.
    ///
    /// - Parameters:
    ///   - privateWindow: Suppresses automatic opening and persistent records.
    ///   - tick: Suspends until the next progress sample.
    ///   - files: A destination inside the sandbox.
    ///   - open: Opens only a completed, quarantined PDF.
    init(
        privateWindow: Bool = false,
        tick: @escaping () async throws -> Void = { try await Task.sleep(for: .milliseconds(100)) },
        files: any DownloadStorage = DownloadFiles(
            root: URL.applicationSupportDirectory.appending(path: "Downloads", directoryHint: .isDirectory)),
        open: @escaping (URL) async throws -> Void = DownloadFiles.preview
    ) {
        self.privateWindow = privateWindow
        self.files = files
        self.open = open
        self.tick = tick
    }

    func receive(_ transfer: any FileTransfer) {
        guard !closing, transfer.initiated, transfer.source.url.scheme?.lowercased() == "https" else { return }
        let item = DownloadItem(transfer, files: files, tick: tick, open: privateWindow ? nil : open)
        item.reviewRequired = privateWindow || !keepFlagged()
        item.saved = { [weak self] receipt in
            guard let self, let archive else { return }
            do { try await archive.storage.record(receipt, in: archive.space) } catch { unavailable = true }
        }
        items.insert(item, at: 0)
        arrival = UUID()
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
        /// Quarantined and waiting for an explicit choice before creating a receipt.
        case review
        /// The person declined to keep the file.
        case discarded
        /// A completed file safe to reveal in Finder.
        case saved(URL)
        /// A saved PDF that Preview could not open.
        case previewFailed(URL)
        /// The file could not be saved or verified.
        case failed
    }

    /// Whether the file needs approval under the preference in effect when the transfer started.
    var reviewRequired = true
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
    /// Browser-selected destination name, absent until the server responds.
    var name: String? { target?.lastPathComponent }
    /// Whether a program, script or unknown format merits extra caution.
    private(set) var caution = false
    /// The reference ready for Finder or export, only after quarantine verification.
    private(set) var receipt: DownloadReceipt?
    /// Stores a verified reference for future launches.
    @ObservationIgnored var saved: ((DownloadReceipt) async -> Void)?
    /// Whether quitting would interrupt an attempt or lose a pending resume.
    var unfinished: Bool {
        switch phase {
        case .running, .pausing, .restarting, .checking, .paused, .review: true
        case .failed: canResume
        case .saved, .previewFailed, .discarded: false
        }
    }
    private var ending = false
    @ObservationIgnored private var settled: CheckedContinuation<Void, Never>?
    private let transfer: any FileTransfer
    private let files: any DownloadStorage
    private let tick: () async throws -> Void
    private let open: ((URL) async throws -> Void)?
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
    ///   - open: The PDF viewer, absent for private downloads.
    init(
        _ transfer: any FileTransfer, files: any DownloadStorage, tick: @escaping () async throws -> Void,
        open: ((URL) async throws -> Void)?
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
                let fraction = self?.transfer.fraction.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
                if self?.progress != fraction { self?.progress = fraction }
                do { try await tick() } catch { return }
            }
        }
    }

    func destination(name: String, mime: String?) async -> URL? {
        let id = attempt
        guard phase == .running else { return nil }
        do {
            let url = try await files.prepare(name, mime: mime)
            guard id == attempt, phase == .running, !ending else {
                do { try await files.discard(url) } catch { cleanupFailed = true }
                return nil
            }
            caution = DownloadFiles.caution(name, mime: mime)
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
        defer { settle() }
        sampling?.cancel()
        resumeData = await transfer.pause()
        phase = resumeData == nil ? .failed : .paused
    }

    /// Continues the partial file when resume information exists.
    func resume() async {
        guard !ending, canResume else { return }
        await start(resumeData)
    }

    /// Starts over with a fresh destination after failure or pause.
    func retry() async {
        guard !ending, phase == .failed || phase == .paused else { return }
        await start(nil)
    }

    private func start(_ data: Data?) async {
        phase = .restarting
        defer { settle() }
        attempt = UUID()
        guard await transfer.restart(using: data) else {
            phase = .failed
            return
        }
        let abandoned = data == nil ? target : nil
        if data == nil {
            target = nil
            progress = nil
        }
        resumeData = nil
        phase = .running
        sample()
        if let abandoned {
            do { try await files.discard(abandoned) } catch { cleanupFailed = true }
        }
    }

    private func settle() {
        settled?.resume()
        settled = nil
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
                if !caution && !pdf { caution = await DownloadFiles.program(target) }
                progress = 1
                if caution && reviewRequired {
                    phase = .review
                    return
                }
                await record(target)
                if let open, !caution && pdf && transfer.initiated && !ending {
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

    private func record(_ target: URL) async {
        if let record = DownloadReceipt(url: target, site: site, caution: caution) {
            receipt = record
            await saved?(record)
        }
    }

    /// Resolves a warning once and verifies quarantine again before keeping the file.
    ///
    /// - Parameter keep: Whether to retain the file without launching it.
    func decide(keep: Bool) {
        guard !ending, phase == .review, let target else { return }
        phase = .checking
        checking = Task { [weak self, files] in
            do {
                if keep {
                    _ = try await files.seal(target)
                    guard let self else { return }
                    await record(target)
                    phase = .saved(target)
                } else {
                    try await files.discard(target)
                    self?.phase = .discarded
                }
            } catch {
                if keep {
                    do { try await files.discard(target) } catch { self?.cleanupFailed = true }
                } else {
                    self?.cleanupFailed = true
                }
                self?.phase = .failed
            }
        }
    }

    /// Stops this attempt at confirmed quit and removes any incomplete file.
    func end() async {
        guard !ending else { return }
        ending = true
        if phase == .pausing || phase == .restarting {
            await withCheckedContinuation { settled = $0 }
        }
        if phase == .running { await pause() }
        await checking?.value
        if phase == .paused || phase == .failed || phase == .review {
            resumeData = nil
            if let target {
                do { try await files.discard(target) } catch { cleanupFailed = true }
            }
            phase = .failed
        }
    }

    deinit {
        sampling?.cancel()
        checking?.cancel()
    }
}
