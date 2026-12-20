import Foundation
import Observation

/// The download list for an ordinary space or a single private window.
@Observable final class DownloadsModel: TransferReceiver {
    /// Accepted transfers, most recent first.
    private(set) var items: [DownloadItem] = []
    private let files: any DownloadStorage
    private let tick: () async throws -> Void
    private let now: () -> ContinuousClock.Instant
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

    /// The five most recent entries in the popover.
    var recentItems: [DownloadItem] { Array(items.prefix(5)) }

    /// Whether the sidebar can open any current or previous item.
    var hasEntries: Bool { !items.isEmpty || !previous.isEmpty || archived }
    /// Whether the list is discarded on window close and never opens a viewer automatically.
    let privateWindow: Bool
    /// Whether quitting could lose an incomplete transfer.
    var unfinished: Bool { items.contains { $0.unfinished } }

    /// Deadline for one brief announcement shared by downloads that start together.
    private(set) var arrival: ContinuousClock.Instant?
    @ObservationIgnored private var animated: ContinuousClock.Instant?

    /// Claims a single arrival animation for the active window, even with a hidden sidebar.
    ///
    /// - Parameter id: The current announcement deadline.
    /// - Returns: Whether this window should play it.
    func consume(_ id: ContinuousClock.Instant) -> Bool {
        guard id == arrival, animated != id, now() < id else { return false }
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
                running.sampleIncrement = 125_000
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
        items.removeAll { !$0.unfinished && $0.receipt != nil }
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
    ///   - now: The monotonic sample clock.
    ///   - files: A destination inside the sandbox.
    ///   - open: Opens only a completed, quarantined PDF.
    init(
        privateWindow: Bool = false,
        tick: @escaping () async throws -> Void = { try await Task.sleep(for: .milliseconds(100)) },
        now: @escaping () -> ContinuousClock.Instant = { .now },
        files: any DownloadStorage = DownloadFiles(
            root: URL.applicationSupportDirectory.appending(path: "Downloads", directoryHint: .isDirectory)),
        open: @escaping (URL) async throws -> Void = DownloadFiles.preview
    ) {
        self.privateWindow = privateWindow
        self.files = files
        self.open = open
        self.tick = tick
        self.now = now
    }

    func receive(_ transfer: any FileTransfer) {
        guard !closing, transfer.initiated, transfer.source.url.scheme?.lowercased() == "https" else { return }
        let item = DownloadItem(transfer, files: files, tick: tick, now: now, open: privateWindow ? nil : open)
        item.removed = { [weak self, weak item] in
            guard let self, let item else { return }
            items.removeAll { $0 === item }
        }
        item.saved = { [weak self] receipt in
            guard let self, let archive else { return }
            do { try await archive.storage.record(receipt, in: archive.space) } catch { unavailable = true }
        }
        items.insert(item, at: 0)
        let start = now()
        if let arrival, start < arrival { return }
        arrival = start + .milliseconds(1600)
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
        /// Waiting for the transfer to stop and its incomplete file to be removed.
        case cancelling
        /// The transfer stopped and its incomplete destination was removed.
        case cancelled
        /// A completed file safe to reveal in Finder.
        case saved(URL)
        /// A saved PDF that Preview could not open.
        case previewFailed(URL)
        /// The file could not be saved or verified.
        case failed
    }

    /// Whether the transport could not confirm cancellation or an incomplete file could not be removed.
    private(set) var cleanupFailed = false
    /// The original server, never a suggested label.
    let site: String
    /// Current transfer state.
    private(set) var phase = Phase.running
    /// The latest sampled fraction, or nil when unknown.
    private(set) var progress: Double?
    /// Recent received bytes per second, absent until a running sample is available.
    private(set) var bytesPerSecond: Int64?
    /// Whether this attempt can be stopped and its incomplete destinations removed.
    var canCancel: Bool { !ending && (phase == .running || phase == .paused || phase == .failed) }
    /// Whether the server provided information to continue the partial file.
    var canResume: Bool { resumeData != nil && (phase == .paused || phase == .failed) }
    /// Whether the UI can offer pause and retry with this transport.
    var supportsRestart: Bool { transfer.supportsRestart }
    /// Browser-selected destination name, absent until the server responds.
    var name: String? { target?.lastPathComponent }
    /// Whether a program, script or unknown format merits extra caution.
    private(set) var caution = false
    /// The reference ready for Finder or export, only after quarantine verification.
    private(set) var receipt: DownloadReceipt?
    /// Stores a verified reference for future launches.
    @ObservationIgnored var saved: ((DownloadReceipt) async -> Void)?
    /// Removes a successfully cancelled entry from its owning list.
    @ObservationIgnored var removed: (() -> Void)?
    /// Whether quitting would interrupt an attempt or lose a pending resume.
    var unfinished: Bool {
        switch phase {
        case .running, .pausing, .restarting, .checking, .paused, .cancelling: true
        case .failed: canResume || !partials.isEmpty
        case .saved, .previewFailed, .cancelled: false
        }
    }
    private var ending = false
    @ObservationIgnored private var settled: CheckedContinuation<Void, Never>?
    private let transfer: any FileTransfer
    private let files: any DownloadStorage
    private let tick: () async throws -> Void
    private let now: () -> ContinuousClock.Instant
    private let open: ((URL) async throws -> Void)?
    private var target: URL?
    private var partials: Set<URL> = []
    @ObservationIgnored private var preparing = false
    @ObservationIgnored private var preparationSettled: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var discarding: Task<Void, Never>?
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
    ///   - now: The monotonic sample clock.
    ///   - open: The PDF viewer, absent for private downloads.
    init(
        _ transfer: any FileTransfer, files: any DownloadStorage, tick: @escaping () async throws -> Void,
        now: @escaping () -> ContinuousClock.Instant, open: ((URL) async throws -> Void)?
    ) {
        self.transfer = transfer
        self.files = files
        self.open = open
        self.tick = tick
        self.now = now
        site = transfer.source.authority
        transfer.observer = self
        sample()
    }

    private func sample() {
        sampling?.cancel()
        bytesPerSecond = nil
        sampling = Task { [weak self, tick, now] in
            var baseline: (bytes: Int64, time: ContinuousClock.Instant)?
            while !Task.isCancelled, self?.phase == .running {
                let fraction = self?.transfer.fraction.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
                if self?.progress != fraction { self?.progress = fraction }
                let instant = now()
                if let current = self?.transfer.receivedBytes, current >= 0 {
                    if let previous = baseline, current >= previous.bytes {
                        let elapsed = previous.time.duration(to: instant)
                        if elapsed >= .milliseconds(500) {
                            let components = elapsed.components
                            let seconds = Double(components.seconds) + Double(components.attoseconds) / 1e18
                            let rate = Int64(exactly: (Double(current - previous.bytes) / seconds).rounded())
                            if self?.bytesPerSecond != rate { self?.bytesPerSecond = rate }
                            baseline = (current, instant)
                        }
                    } else {
                        baseline = (current, instant)
                        if self?.bytesPerSecond != nil { self?.bytesPerSecond = nil }
                    }
                } else {
                    baseline = nil
                    if self?.bytesPerSecond != nil { self?.bytesPerSecond = nil }
                }
                do { try await tick() } catch { return }
            }
        }
    }

    private func stopSampling() {
        sampling?.cancel()
        bytesPerSecond = nil
    }

    func destination(name: String, mime: String?) async -> URL? {
        let id = attempt
        guard phase == .running, !preparing else { return nil }
        preparing = true
        defer {
            preparing = false
            preparationSettled?.resume()
            preparationSettled = nil
        }
        do {
            let url = try await files.prepare(name, mime: mime)
            partials.insert(url)
            guard id == attempt, phase == .running, !ending else {
                await discard(url)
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

    private func finishPreparation() async {
        if preparing { await withCheckedContinuation { preparationSettled = $0 } }
    }

    /// Pauses a transfer if the server supports it, otherwise leaves a retryable failure.
    func pause() async {
        guard phase == .running else { return }
        phase = .pausing
        defer { settle() }
        stopSampling()
        resumeData = await transfer.pause()
        await finishPreparation()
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
        attempt = UUID()
        await finishPreparation()
        await discarding?.value
        guard await transfer.restart(using: data) else {
            phase = .failed
            settle()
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
        settle()
        if let abandoned {
            let removal = Task {
                await discard(abandoned)
                discarding = nil
            }
            discarding = removal
            await removal.value
        }
    }

    private func settle() {
        settled?.resume()
        settled = nil
    }

    func failed(resume data: Data?) {
        guard phase == .running else { return }
        stopSampling()
        resumeData = data
        phase = .failed
    }

    func finished() {
        guard phase == .running else { return }
        stopSampling()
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
                partials.remove(target)
                await record(target)
                if let open, !caution && pdf && transfer.initiated && !ending {
                    do { try await open(target) } catch {
                        phase = .previewFailed(target)
                        return
                    }
                }
                phase = .saved(target)
            } catch {
                await self?.discard(target)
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

    private func discard(_ url: URL) async {
        do {
            try await files.discard(url)
            partials.remove(url)
        } catch { cleanupFailed = true }
    }

    private func stopAndDiscard() async -> Bool {
        stopSampling()
        attempt = UUID()
        resumeData = nil
        let stopped = await transfer.cancel()
        await finishPreparation()
        await discarding?.value
        guard stopped || partials.isEmpty else {
            cleanupFailed = true
            return false
        }
        cleanupFailed = false
        for partial in partials { await discard(partial) }
        if partials.isEmpty { target = nil }
        return !cleanupFailed
    }

    /// Stops an unfinished attempt, deletes its partial file and forgets the entry on success.
    func cancel() async {
        guard canCancel else { return }
        phase = .cancelling
        defer { settle() }
        if await stopAndDiscard() {
            phase = .cancelled
            removed?()
        } else {
            phase = .failed
        }
    }

    /// Stops this attempt at confirmed quit and removes any incomplete file.
    func end() async {
        guard !ending else { return }
        ending = true
        if phase == .pausing || phase == .restarting || phase == .cancelling {
            await withCheckedContinuation { settled = $0 }
        }
        await checking?.value
        if phase == .running || phase == .paused || phase == .failed {
            phase = .cancelling
            _ = await stopAndDiscard()
            phase = .failed
        }
    }

    deinit {
        sampling?.cancel()
        checking?.cancel()
    }
}
