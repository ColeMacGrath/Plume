import Foundation
import XPC

/// A Chromium download bound to one page and one CEF download identifier.
///
/// Plume chooses the destination and independently checks quarantine on completion.
final class ChromiumTransfer: FileTransfer {
    let source: WebAddress
    let initiated = true
    let supportsRestart = false
    let allowsAutomaticOpen: Bool
    var supportsPause: Bool { !generated && active && pausable && !paused && control == nil }
    var canDownloadAgain: Bool {
        retryAuthorized && origin?.canRetryDownload(generation: generation) == true
    }
    weak var observer: (any TransferObserver)?
    /// CEF's bounded progress, absent for unknown lengths.
    var percent: Int64?
    var fraction: Double? { percent.map { Double($0) / 100 } }
    /// CEF’s received byte count, including transfers with an unknown length.
    var receivedBytes: Int64?
    private let page: String
    private let id: Int64
    private weak var origin: ChromiumPage?
    private let generation: UUID
    private let generated: Bool
    private let sendCommand: (String) -> Void
    private var retryAuthorized = false
    private var pausable = false
    private var paused = false
    private var resumeToken: Data?
    private var control: CheckedContinuation<Bool, Never>?
    private var wantsPause = false
    private var controlTimeout: Task<Void, Never>?
    private var active = true
    private var stopped = false
    private var cancellation: CheckedContinuation<Bool, Never>?
    private var timeout: Task<Void, Never>?
    private var preparation: Task<Void, Never>?

    /// Binds a validated source to its original page and transfer.
    ///
    /// - Parameters:
    ///   - source: The HTTPS GET accepted by CEF, or the verified document for a generated file.
    ///   - page: The initiating page identifier.
    ///   - id: The CEF download identifier.
    ///   - origin: The original live page, held weakly.
    ///   - generation: The page lifetime that received the validated download.
    ///   - generated: Whether the resource is one-use and must not be reopened or replayed.
    ///   - command: Optional transport for exercising native state replies in tests.
    init(
        source: WebAddress, page: String, id: Int64, origin: ChromiumPage? = nil, generation: UUID = UUID(),
        generated: Bool = false, command: ((String) -> Void)? = nil
    ) {
        self.source = source
        self.page = page
        self.id = id
        self.origin = origin
        self.generation = generation
        self.generated = generated
        allowsAutomaticOpen = !generated
        sendCommand =
            command ?? { operation in
                ChromiumEngine.shared.send(operation, page: page) { $0["id"] = id }
            }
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
                if !(await cancel(allowAgain: false)) { observer?.failed(resume: nil) }
                return
            }
            let directory = url.deletingLastPathComponent()
            guard DownloadFiles.valid(url.lastPathComponent), UUID(uuidString: directory.lastPathComponent) != nil,
                directory.deletingLastPathComponent().standardizedFileURL == DownloadFiles.directory.standardizedFileURL
            else {
                if !(await cancel(allowAgain: false)) { observer?.failed(resume: nil) }
                return
            }
            // The directory descriptor grants only a fresh, app-owned staging directory.
            let handle = unsafe open(directory.path(percentEncoded: false), O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard handle >= 0 else {
                if !(await cancel(allowAgain: false)) { observer?.failed(resume: nil) }
                return
            }
            defer { close(handle) }
            ChromiumEngine.shared.send("destination", page: page) { message in
                message["id"] = id
                message["name"] = url.lastPathComponent
                message.withUnsafeUnderlyingDictionary {
                    unsafe xpc_dictionary_set_fd($0, ChromiumMessage.directory, handle)
                }
            }
        }
    }

    /// Delivers one terminal result and cancels unfinished setup.
    ///
    /// - Parameters:
    ///   - success: Whether CEF completed the expected destination.
    ///   - again: Whether the native page retained a one-use retry grant.
    func end(success: Bool, again: Bool) {
        guard active else { return }
        active = false
        stopped = true
        retryAuthorized = again && !generated
        resumeToken = nil
        settleControl(false)
        settleCancellation(true)
        preparation?.cancel()
        preparation = nil
        if success { observer?.finished() } else { observer?.failed(resume: nil) }
    }

    /// Ends the local transfer on loss of its page without claiming the remote writer stopped.
    func transportLost() {
        retryAuthorized = false
        resumeToken = nil
        settleControl(false)
        guard active else { return }
        active = false
        settleCancellation(false)
        preparation?.cancel()
        preparation = nil
        observer?.failed(resume: nil)
    }

    private func settleCancellation(_ stopped: Bool) {
        timeout?.cancel()
        timeout = nil
        cancellation?.resume(returning: stopped)
        cancellation = nil
    }

    /// Stops the transfer and discards all replay authority when routing changes.
    func routingChanged() {
        guard active else { return }
        sendCommand("cancelDownload")
        transportLost()
    }

    func cancel() async -> Bool { await cancel(allowAgain: true) }

    private func cancel(allowAgain: Bool) async -> Bool {
        resumeToken = nil
        guard active else { return stopped }
        if !allowAgain { retryAuthorized = false }
        guard cancellation == nil else { return false }
        settleControl(false)
        preparation?.cancel()
        return await withCheckedContinuation { continuation in
            cancellation = continuation
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                self?.settleCancellation(false)
            }
            sendCommand(allowAgain ? "stopDownload" : "cancelDownload")
        }
    }

    /// Applies CEF's actual pause status and progress for the active download.
    /// - Parameters:
    ///   - paused: Whether the writer is paused.
    ///   - pausable: Whether CEF has a destination and native control callback.
    func update(paused: Bool, pausable: Bool) {
        guard active else { return }
        self.paused = paused
        self.pausable = pausable
        if control != nil && paused == wantsPause {
            settleControl(true)
        }
    }

    /// Handles refusal to control an absent or unprepared native download.
    func controlRejected() {
        guard control != nil else { return }
        settleControl(false)
    }

    private func settleControl(_ accepted: Bool) {
        controlTimeout?.cancel()
        controlTimeout = nil
        control?.resume(returning: accepted)
        control = nil
    }

    private func requestPause(_ pause: Bool) async -> Bool {
        guard !generated, active, pausable, paused != pause, control == nil, cancellation == nil else { return false }
        wantsPause = pause
        return await withCheckedContinuation { continuation in
            control = continuation
            controlTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let self, control != nil else { return }
                // A missing acknowledgement may leave a writer running. Ask CEF to
                // stop it and invalidate resume, retaining the partial until confirmed.
                resumeToken = nil
                sendCommand("cancelDownload")
                settleControl(false)
            }
            sendCommand(pause ? "pauseDownload" : "resumeDownload")
        }
    }

    func pause() async -> Data? {
        guard await requestPause(true), active, paused else { return nil }
        let data = Data(UUID().uuidString.utf8)
        resumeToken = data
        return data
    }

    func restart(using data: Data?) async -> Bool {
        guard let data, data == resumeToken, paused,
            await requestPause(false), active, !paused
        else { return false }
        resumeToken = nil
        return true
    }

    /// Discards the one-use native grant when its terminal row is forgotten.
    func invalidateDownloadAgain() {
        retryAuthorized = false
        origin?.forgetDownloadAgain(id: id, generation: generation)
    }

    func downloadAgain(into receiver: any TransferReceiver) async -> Bool {
        guard canDownloadAgain, let origin, origin.status.downloads === receiver else { return false }
        retryAuthorized = false
        return await origin.downloadAgain(id: id, source: source, generation: generation, into: receiver)
    }
}
