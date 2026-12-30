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
    /// Where verified files are delivered, or nil to keep them in the app's own storage.
    private let location: DownloadLocation?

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
            archiveIdentity = UUID()
            archiveRevision += 1
            previous = []
            archived = newValue?.hasRecords == true
        }
    }
    private var ordinaryArchive: DownloadArchive?
    private var archived = false
    @ObservationIgnored private var archiveIdentity = UUID()
    @ObservationIgnored private var archiveRevision = 0
    @ObservationIgnored private var archivePending: Task<Bool, Never>?

    /// The five most recent entries in the popover.
    var recentItems: [DownloadItem] { Array(items.prefix(5)) }

    /// Whether the sidebar can open any current or previous item.
    var hasEntries: Bool { !items.isEmpty || !previous.isEmpty || archived }
    /// Whether the list is discarded on window close and never opens a viewer automatically.
    let privateWindow: Bool
    /// Whether quitting could lose an incomplete transfer.
    var unfinished: Bool { items.contains { $0.unfinished } }

    /// The share of all running files that arrived, or nil while none runs.
    var progress: Double? {
        let running = items.filter { $0.phase == .running }
        guard !running.isEmpty else { return nil }
        return running.reduce(0) { $0 + ($1.progress ?? 0) } / Double(running.count)
    }

    /// A download that began or ended, which one window tells the person about.
    struct News {
        /// The transfer.
        let item: DownloadItem
        /// Whether it ended, rather than began.
        let ended: Bool
        /// When it happened.
        let time: ContinuousClock.Instant
    }

    /// What no window has shown yet.
    private(set) var news: [News] = []
    /// After this long, a start is no longer worth showing.
    private static let fresh = Duration.milliseconds(1600)

    /// Hands the news to the active window, once, even with a hidden sidebar.
    ///
    /// An end waits until the person is back in Plume. A start they missed says nothing new by then.
    ///
    /// - Returns: The news in the order it happened.
    func takeNews() -> [News] {
        guard !news.isEmpty else { return [] }
        let time = now()
        defer { news = [] }
        return news.filter { $0.ended || time - $0.time < Self.fresh }
    }

    private func tell(_ item: DownloadItem, ended: Bool) {
        guard !closing else { return }
        // A download that starts again replaces what was said about it.
        news.removeAll { $0.item === item || !$0.ended && now() - $0.time >= Self.fresh }
        news.append(News(item: item, ended: ended, time: now()))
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
            let file = DownloadPolicy.directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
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
        let revision = archiveRevision
        _ = await archivePending?.value
        guard revision == archiveRevision else { return }
        do {
            let entries = try await archive.storage.receipts(in: archive.space)
            guard revision == archiveRevision else { return }
            let live = Set(items.compactMap { $0.receipt?.id })
            archived = !entries.isEmpty
            previous = entries.filter { !live.contains($0.id) }
            unavailable = false
        } catch {
            if revision == archiveRevision { unavailable = true }
        }
    }

    // Order writes and deletions even when the storage actor is busy, and invalidate old restores.
    private func mutateArchive(_ action: @escaping (DownloadArchive) async throws -> Void) async -> Bool {
        guard let archive else { return true }
        let identity = archiveIdentity
        archiveRevision += 1
        let pending = archivePending
        let operation = Task { [weak self] in
            _ = await pending?.value
            guard let self, archiveIdentity == identity else { return false }
            do {
                try await action(archive)
                guard archiveIdentity == identity else { return false }
                archived = archive.hasRecords
                unavailable = false
                return true
            } catch {
                if archiveIdentity == identity { unavailable = true }
                return false
            }
        }
        archivePending = operation
        return await operation.value
    }

    /// Clears safe terminal rows and their stored references without removing any saved files.
    ///
    /// - Returns: Whether the stored references are gone.
    @discardableResult func clear() async -> Bool {
        let finished = items.filter(\.canRemove)
        for item in finished { item.removing = true }
        defer { for item in finished { item.removing = false } }
        let clearing = Set(finished.map(\.id))
        let preserving = Set(items.filter { !clearing.contains($0.id) }.compactMap { $0.receipt?.id })
        guard
            await mutateArchive({ archive in
                try await archive.storage.clearReceipts(in: archive.space, preserving: preserving)
            })
        else { return false }
        previous = []
        for item in finished { item.forget() }
        items.removeAll { clearing.contains($0.id) }
        return true
    }

    /// Removes a safe terminal row from this list and its protected archive.
    /// - Parameter item: The live row owned by this list.
    func remove(_ item: DownloadItem) async {
        guard items.contains(where: { $0 === item }), item.canRemove else { return }
        item.removing = true
        defer { item.removing = false }
        if let receipt = item.receipt {
            guard
                await mutateArchive({ archive in
                    try await archive.storage.removeReceipt(receipt, in: archive.space)
                })
            else { return }
        }
        item.forget()
        items.removeAll { $0 === item }
    }

    /// Removes one existing archived reference without opening or deleting the completed file.
    /// - Parameter file: A receipt displayed in this list for the current space.
    func remove(_ file: DownloadReceipt) async {
        guard previous.contains(where: { $0.matches(file) }) else { return }
        guard
            await mutateArchive({ archive in
                try await archive.storage.removeReceipt(file, in: archive.space)
            })
        else { return }
        previous.removeAll { $0.matches(file) }
    }

    /// Cancels unfinished work at quit or private window close and drains file verification.
    func end() async {
        guard !closing else { return }
        closing = true
        for item in items { await item.end() }
        if privateWindow {
            // Whatever one of them could not remove goes with the window’s own folder.
            await files.finish()
            for item in items { item.forget() }
            items.removeAll()
            previous.removeAll()
            news = []
        }
    }

    /// Creates a list with replaceable storage and PDF presentation for tests.
    ///
    /// - Parameters:
    ///   - privateWindow: Suppresses automatic opening and persistent records.
    ///   - tick: Suspends until the next progress sample.
    ///   - now: The monotonic sample clock.
    ///   - files: A destination inside the sandbox, or nil for the usual one of this kind of window.
    ///   - open: Opens only a completed, quarantined PDF.
    ///   - location: The person's download folder. Tests leave it out to keep files in their temporary root.
    init(
        privateWindow: Bool = false,
        tick: @escaping () async throws -> Void = { try await Task.sleep(for: .milliseconds(100)) },
        now: @escaping () -> ContinuousClock.Instant = { .now },
        files: (any DownloadStorage)? = nil,
        open: @escaping (URL) async throws -> Void = DownloadFiles.preview,
        location: DownloadLocation? = nil
    ) {
        self.privateWindow = privateWindow
        self.location = location
        self.files =
            files ?? (privateWindow ? PrivateDownloadFiles() : DownloadFiles(root: DownloadPolicy.directory))
        self.open = open
        self.tick = tick
        self.now = now
    }

    func receive(_ transfer: any FileTransfer) {
        guard !closing, transfer.initiated, transfer.source.url.scheme?.lowercased() == "https" else { return }
        let item = DownloadItem(
            transfer, files: files, tick: tick, now: now, open: privateWindow ? nil : open, location: location,
            forgetting: privateWindow)
        item.repeatDownload = { [weak self] transport in
            guard let self, !closing else { return false }
            return await transport.downloadAgain(into: self)
        }
        item.saved = { [weak self] receipt in
            guard let self else { return }
            _ = await mutateArchive { archive in
                try await archive.storage.record(receipt, in: archive.space)
            }
        }
        item.ended = { [weak self, weak item] in
            if let item { self?.tell(item, ended: true) }
        }
        items.insert(item, at: 0)
        tell(item, ended: false)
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

    /// Why a saved file is not where the person wanted it.
    enum Setback: Equatable {
        /// It could not reach the chosen folder, so Plume kept it.
        case kept
        /// The file it should replace lost its place. The address says where that earlier file is now.
        case displaced(URL)
    }

    /// Whether the transport could not confirm cancellation or an incomplete file could not be removed.
    var cleanupFailed: Bool { stopFailed || !stuck.isEmpty }
    /// Whether an incomplete file of an earlier attempt is left although this one ended well.
    var canCleanUp: Bool {
        switch phase {
        case .saved, .previewFailed: !stuck.isEmpty && !ending && !removing
        default: false
        }
    }
    /// What the person should know about the place of the saved file.
    private(set) var setback: Setback?
    private var stopFailed = false
    // Incomplete files that a try to remove them left behind.
    private var stuck: Set<URL> = []
    /// The original server, never a suggested label.
    let site: String
    /// Current transfer state.
    private(set) var phase = Phase.running {
        didSet {
            // Stopping a download by hand needs no news.
            guard outcome != nil, phase != oldValue, oldValue != .cancelling, !ending else { return }
            ended?()
        }
    }
    /// Whether the file was saved, or nil while it is on its way or after the person cancelled it.
    var outcome: Bool? {
        switch phase {
        case .saved, .previewFailed: true
        case .failed: false
        default: nil
        }
    }
    /// The latest sampled fraction, or nil when unknown.
    private(set) var progress: Double?
    /// Recent received bytes per second, absent until a running sample is available.
    private(set) var bytesPerSecond: Int64?
    /// Whether this attempt can be stopped and its incomplete destinations removed.
    var canCancel: Bool {
        !ending && !removing && !repeating
            && (phase == .running || phase == .paused || (phase == .failed && !canRemove))
    }
    /// Whether the server provided information to continue the partial file.
    var canResume: Bool { resumeData != nil && (phase == .paused || phase == .failed) }
    /// Whether the transport can pause the current attempt.
    private(set) var supportsPause: Bool
    /// Whether the transport can retry the existing row with a fresh request.
    var supportsRestart: Bool { transfer.supportsRestart }
    /// Whether a separate new download can be started from this safe terminal row.
    var canDownloadAgain: Bool { canRemove && !ending && repeatDownload != nil && transfer.canDownloadAgain }
    /// Whether a request to download again could not be started.
    private(set) var downloadAgainFailed = false
    /// Whether this terminal row can be forgotten without losing an incomplete file or writer.
    var canRemove: Bool {
        guard !removing, !repeating, !preparing, !cleanupFailed, partials.isEmpty else { return false }
        switch phase {
        case .saved, .previewFailed, .cancelled: return true
        case .failed: return !writerMayBeActive && partials.isEmpty && resumeData == nil
        default: return false
        }
    }
    /// Browser-selected destination name, retained after cancellation.
    private(set) var name: String?
    /// Whether a program, script or unknown format merits extra caution.
    private(set) var caution = false
    /// The reference ready for Finder or export, only after quarantine verification.
    private(set) var receipt: DownloadReceipt?
    /// Stores a verified reference for future launches.
    @ObservationIgnored var saved: ((DownloadReceipt) async -> Void)?
    /// Runs when the file is saved or the download fails.
    @ObservationIgnored fileprivate var ended: (() -> Void)?
    /// Starts a new row through the owning receiver when available.
    @ObservationIgnored var repeatDownload: ((any FileTransfer) async -> Bool)?
    fileprivate var removing = false
    private var repeating = false
    private var writerMayBeActive = true
    /// Whether quitting would interrupt an attempt or lose a pending resume.
    var unfinished: Bool {
        switch phase {
        case .running, .pausing, .restarting, .checking, .paused, .cancelling: true
        case .failed: canResume || !partials.isEmpty || cleanupFailed || writerMayBeActive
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
    private let location: DownloadLocation?
    /// Whether the saved file must not say which website it came from.
    private let forgetting: Bool
    private var program = false
    // The exact file approved in a save panel for this transfer.
    private var chosen: DownloadLocation.Destination?
    private var requestedPreview = false
    // Only a file the server also declared as a PDF may open automatically.
    private var declaredPDF = false
    private var target: URL?
    private var partials: Set<URL> = []
    @ObservationIgnored private var preparing = false
    @ObservationIgnored private var preparationSettled: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var discarding: Task<Void, Never>?
    private var resumeData: Data?
    private var attempt = UUID()
    private enum DeferredTerminal {
        case finished
        case failed(Data?)
    }
    private var deferredTerminal: DeferredTerminal?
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
    ///   - location: Where the verified file is delivered, or nil to keep it in staging.
    ///   - forgetting: Whether the saved file must not say which website it came from.
    init(
        _ transfer: any FileTransfer, files: any DownloadStorage, tick: @escaping () async throws -> Void,
        now: @escaping () -> ContinuousClock.Instant, open: ((URL) async throws -> Void)?,
        location: DownloadLocation? = nil, forgetting: Bool = false
    ) {
        self.transfer = transfer
        self.forgetting = forgetting
        self.location = location
        supportsPause = transfer.supportsPause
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
            var speed = DownloadRate()
            while !Task.isCancelled, self?.phase == .running {
                if let available = self?.transfer.supportsPause, self?.supportsPause != available {
                    self?.supportsPause = available
                }
                let fraction = self?.transfer.fraction.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
                if self?.progress != fraction { self?.progress = fraction }
                let rate = speed.sample(self?.transfer.receivedBytes, at: now())
                if self?.bytesPerSecond != rate { self?.bytesPerSecond = rate }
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
            #if os(macOS)
                if let location, location.asks, chosen == nil {
                    // The transfer waits while the person decides. Cancelling the panel cancels the download.
                    let picked = await location.ask(for: url.lastPathComponent)
                    guard let picked, id == attempt, phase == .running, !ending else {
                        await discard(url)
                        if picked == nil, id == attempt, phase == .running {
                            stopSampling()
                            writerMayBeActive = false
                            self.name = url.lastPathComponent
                            phase = .cancelled
                        }
                        return nil
                    }
                    chosen = picked
                }
            #endif
            caution = DownloadPolicy.caution(name, mime: mime)
            requestedPreview = location?.opensPDFs == true
            declaredPDF = mime?.lowercased() == "application/pdf"
            target = url
            self.name = chosen?.url.lastPathComponent ?? url.lastPathComponent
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
        guard !ending, phase == .running, transfer.supportsPause else { return }
        phase = .pausing
        defer { settle() }
        stopSampling()
        let data = await transfer.pause()
        await finishPreparation()
        resumeData = data
        phase = data == nil ? .failed : .paused
        if data != nil { writerMayBeActive = false }
        applyDeferredTerminal(pauseData: data)
    }

    /// Continues the partial file when resume information exists.
    func resume() async {
        guard !ending, !removing, !repeating, canResume else { return }
        await start(resumeData)
    }

    /// Starts over with a fresh destination after failure or pause.
    func retry() async {
        guard !ending, !removing, !repeating, supportsRestart, phase == .failed || phase == .paused else { return }
        await start(nil)
    }

    /// Continues the partial file after a failure when that is possible, and starts over otherwise.
    func tryAgain() async {
        if canResume { await resume() } else { await retry() }
    }

    /// Starts a separate fresh download, keeping this terminal entry and its file.
    func downloadAgain() async {
        guard canRemove, !ending, let repeatDownload else { return }
        guard transfer.canDownloadAgain else {
            // The original tab may have closed while the list was still visible.
            downloadAgainFailed = true
            return
        }
        repeating = true
        downloadAgainFailed = false
        defer {
            repeating = false
            settle()
        }
        downloadAgainFailed = await !repeatDownload(transfer)
    }

    fileprivate func forget() {
        repeatDownload = nil
        transfer.invalidateDownloadAgain()
    }

    private func start(_ data: Data?) async {
        phase = .restarting
        defer { settle() }
        attempt = UUID()
        await finishPreparation()
        await discarding?.value
        let abandoned = data == nil ? target : nil
        guard await transfer.restart(using: data) else {
            phase = .failed
            applyDeferredTerminal()
            return
        }
        if data == nil {
            target = nil
            progress = nil
            setback = nil
            // The server may offer something else this time, so an earlier answer doesn’t cover it.
            chosen = nil
        }
        resumeData = nil
        // The transport only starts again once the earlier attempt has stopped.
        stopFailed = false
        writerMayBeActive = true
        phase = .running
        applyDeferredTerminal()
        if phase == .running { sample() }
        if let abandoned {
            let removal = Task {
                await discard(abandoned)
                discarding = nil
            }
            discarding = removal
            await removal.value
        }
    }

    private func applyDeferredTerminal(pauseData: Data? = nil) {
        let event = deferredTerminal
        deferredTerminal = nil
        switch event {
        case .finished:
            complete()
        case .failed(let data):
            if phase == .paused, pauseData != nil { writerMayBeActive = false; return }
            fail(resume: data)
        case nil:
            break
        }
    }

    private func settle() {
        settled?.resume()
        settled = nil
    }

    func failed(resume data: Data?) {
        if phase == .pausing || phase == .restarting {
            if deferredTerminal == nil { deferredTerminal = .failed(data) }
            return
        }
        guard phase == .running || phase == .paused else { return }
        stopSampling()
        fail(resume: data)
    }

    /// Ends a stopped attempt, and removes its partial file when nothing can continue it.
    private func fail(resume data: Data?) {
        writerMayBeActive = false
        resumeData = data
        phase = .failed
        guard data == nil, !ending, let partial = target, partials.contains(partial) else { return }
        discarding = Task {
            await discard(partial)
            discarding = nil
        }
    }

    func finished() {
        if phase == .pausing || phase == .restarting {
            if deferredTerminal == nil { deferredTerminal = .finished }
            return
        }
        guard phase == .running || phase == .paused else { return }
        complete()
    }

    private func complete() {
        stopSampling()
        writerMayBeActive = false
        resumeData = nil
        guard let target else {
            phase = .failed
            return
        }
        phase = .checking
        checking = Task { [weak self, files, forgetting] in
            do {
                let pdf = try await files.seal(target, forgetting: forgetting)
                guard let self, !Task.isCancelled else { return }
                if !pdf { program = await DownloadPolicy.program(target) }
                if program { caution = true }
                progress = 1
                partials.remove(target)
                var delivered: URL?
                switch await location?.deliver(target, chosen: chosen) {
                case .placed(let place):
                    delivered = place
                    name = place.lastPathComponent
                case .refused: setback = .kept
                case .displaced(let original): setback = .displaced(original)
                case nil: break
                }
                let file: URL =
                    if let delivered { delivered } else { try await files.keep(target) }
                await record(file, staged: delivered == nil ? file : target)
                if let open, requestedPreview, location?.opensPDFs == true, delivered != nil,
                    let receipt, receipt.canPreview, pdf, declaredPDF,
                    transfer.initiated, transfer.allowsAutomaticOpen, !ending, !Task.isCancelled
                {
                    do {
                        let verified = try await receipt.verifiedPDF()
                        if location?.opensPDFs == true, !ending, !Task.isCancelled { try await open(verified) }
                    } catch {
                        phase = .previewFailed(file)
                        await cleanUp()
                        return
                    }
                }
                phase = .saved(file)
                await cleanUp()
            } catch {
                await self?.discard(target)
                self?.phase = .failed
            }
        }
    }

    private func record(_ file: URL, staged: URL) async {
        let record =
            if file == staged {
                DownloadReceipt(url: file, site: site, caution: caution, program: program)
            } else if let id = UUID(uuidString: staged.deletingLastPathComponent().lastPathComponent) {
                DownloadReceipt(id: id, delivered: file, site: site, caution: caution, program: program)
            } else {
                DownloadReceipt?.none
            }
        if let record {
            receipt = record
            await saved?(record)
        }
    }

    private func discard(_ url: URL) async {
        do {
            try await files.discard(url)
            partials.remove(url)
            stuck.remove(url)
        } catch {
            partials.insert(url)
            stuck.insert(url)
        }
    }

    /// Tries again to remove incomplete files of earlier attempts, never the saved file.
    func cleanUp() async {
        guard canCleanUp else { return }
        await discardLeftovers()
    }

    private func discardLeftovers() async {
        for leftover in stuck { await discard(leftover) }
    }

    private func stopAndDiscard() async -> Bool {
        stopSampling()
        attempt = UUID()
        resumeData = nil
        let stopped = await transfer.cancel()
        await finishPreparation()
        await discarding?.value
        stopFailed = !stopped
        guard stopped else { return false }
        writerMayBeActive = false
        for partial in partials { await discard(partial) }
        if partials.isEmpty { target = nil }
        return !cleanupFailed
    }

    /// Stops an unfinished attempt and deletes its partial file, retaining the cancelled row.
    func cancel() async {
        guard canCancel else { return }
        phase = .cancelling
        defer { settle() }
        if await stopAndDiscard() {
            phase = .cancelled
        } else {
            phase = .failed
        }
    }

    /// Stops this attempt at confirmed quit and removes any incomplete file.
    func end() async {
        guard !ending else { return }
        ending = true
        if repeating || phase == .pausing || phase == .restarting || phase == .cancelling {
            await withCheckedContinuation { settled = $0 }
        }
        await checking?.value
        if phase == .running || phase == .paused || phase == .failed {
            phase = .cancelling
            _ = await stopAndDiscard()
            phase = .failed
        } else {
            await discardLeftovers()
        }
    }

    deinit {
        sampling?.cancel()
        checking?.cancel()
    }
}
