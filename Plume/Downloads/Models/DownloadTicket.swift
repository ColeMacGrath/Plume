import Accessibility
import Foundation
import Observation

/// What the short notice beside the Downloads button says about one group of files, and for how long.
///
/// Each window has its own. Nothing runs while no notice is open.
@Observable final class DownloadTicket {
    /// What the notice says.
    enum State {
        /// Files are on their way.
        case running
        /// Every file arrived.
        case saved
        /// At least one file didn’t arrive.
        case failed
    }

    /// The files of the notice.
    private(set) var items: [DownloadItem] = []
    /// Whether the notice is on screen.
    private(set) var isOpen = false
    /// Counts the files that landed, so the button can answer each one.
    private(set) var landings = 0
    /// The name of the folder with the saved files, or nil when the app keeps them itself.
    private(set) var folder: String?
    /// Whether files are flying to the button.
    @ObservationIgnored private var isComing = false
    @ObservationIgnored private var closing: Task<Void, Never>?

    /// Whether the notice waits, because the pointer is on it or something else covers it.
    ///
    /// Its time starts again afterwards.
    @ObservationIgnored var isHeld = false {
        didSet { if isHeld != oldValue { wait() } }
    }

    /// Whether the list of downloads is open and already shows everything.
    @ObservationIgnored var isMuted = false

    /// What the files have in common, or nil once the person cancelled all of them.
    var state: State? {
        let items = items.filter { $0.phase != .cancelled && $0.phase != .cancelling }
        guard !items.isEmpty else { return nil }
        if items.contains(where: { $0.outcome == nil }) { return .running }
        return items.contains { $0.outcome == false } ? .failed : .saved
    }

    /// The first failed file that can be tried again.
    var retryable: DownloadItem? {
        items.first { $0.outcome == false && ($0.canResume || $0.supportsRestart) }
    }

    /// The share of all files that arrived, or nil when a server doesn’t say how big a file is.
    var progress: Double? {
        let shares = items.compactMap { $0.outcome == nil ? $0.progress : 1 }
        guard !items.isEmpty, shares.count == items.count else { return nil }
        return shares.reduce(0, +) / Double(shares.count)
    }

    /// Prepares the notice for files that just began, together with those it still shows.
    ///
    /// - Parameter new: The files.
    func begin(_ new: [DownloadItem]) {
        let current = isOpen || isComing ? items.filter { $0.outcome == nil && $0.phase != .cancelled } : []
        items = current + new
        isComing = true
    }

    /// Opens the notice when a file reaches the button.
    func land() {
        isComing = false
        landings += 1
        // Several files land one after another. One announcement names them all.
        open(quietly: isOpen && state == .running)
    }

    /// Tells that a file arrived or failed.
    ///
    /// - Parameter item: The transfer that ended.
    func end(_ item: DownloadItem) {
        // A file that is still flying says how it went when it lands.
        guard !isComing else { return }
        if isOpen, items.contains(where: { $0 === item }) {
            if state != .running { open() }
            return
        }
        items = isOpen && state != .running ? items + [item] : [item]
        open()
    }

    /// Closes the notice.
    ///
    /// The downloads go on.
    func close() {
        closing?.cancel()
        closing = nil
        isComing = false
        isOpen = false
    }

    /// Starts the time of the notice again, after its files changed what they do.
    func wait() {
        closing?.cancel()
        closing = nil
        guard isOpen, !isHeld, let state else { return }
        let time =
            switch state {
            case .running: Theme.ticketStart
            case .saved: Theme.ticketSaved
            case .failed: Theme.ticketFailed
            }
        closing = Task { [weak self] in
            do { try await Task.sleep(for: time) } catch { return }
            self?.close()
        }
    }

    private func open(quietly: Bool = false) {
        guard let state, !isMuted else { return close() }
        folder =
            state == .saved ? items.first?.receipt?.folder.map { FileManager.default.displayName(atPath: $0) } : nil
        isOpen = true
        if !quietly { announce(state) }
        wait()
    }

    private func announce(_ state: State) {
        let name = items.count == 1 ? items.first?.name : nil
        let text: LocalizedStringResource =
            switch state {
            case .running: "Download started"
            case .saved: name.map { "“\($0)” saved" } ?? "Files saved"
            case .failed: name.map { "“\($0)” wasn’t saved" } ?? "The download stopped. Not saved."
            }
        AccessibilityNotification.Announcement(String(localized: text)).post()
    }
}
