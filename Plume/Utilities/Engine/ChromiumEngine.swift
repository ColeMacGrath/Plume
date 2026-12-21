import Foundation
import XPC

/// Receives one page's messages from the Chromium engine.
protocol ChromiumReceiver: AnyObject {
    /// Handles a message the engine addressed to this page. Every value is untrusted.
    ///
    /// - Parameters:
    ///   - operation: The message's operation name.
    ///   - message: The whole message, read through its bounded accessors.
    func receive(_ operation: String, _ message: ChromiumEvent)

    /// Learns that the engine process ended, so the page's content is gone.
    func engineEnded()
}

/// Plume's single connection to its Chromium engine process.
///
/// The engine is an XPC service embedded in Plume. It starts only for Chromium
/// work or an explicit choice in Settings. Opening Plume never preloads the service.
/// Both sides check the other's code signature: same team and the exact signing identifier.
final class ChromiumEngine {
    /// The app's engine connection.
    static let shared = ChromiumEngine()

    /// Whether this copy of Plume carries the engine and its runtime.
    static let installed: Bool = {
        let service = Bundle.main.bundleURL.appending(path: "Contents/XPCServices/PlumeEngine.xpc")
        let framework = service.appending(
            path: "Contents/Helpers/Plume Engine.app/Contents/Frameworks/Chromium Embedded Framework.framework")
        return FileManager.default.fileExists(atPath: framework.path(percentEncoded: false))
    }()

    /// The engine's version once it has answered, for Settings and diagnostics.
    private(set) var version: String?

    private var generation = UUID()
    private var session: XPCSession?
    private var receivers: [String: Weak] = [:]
    private var idle: Task<Void, Never>?
    private var earliestExit = ContinuousClock.now
    private var retiring = false
    private var waiting: [String: CheckedContinuation<Void, Never>] = [:]
    private var erasures: [String: CheckedContinuation<Bool, Never>] = [:]
    private var exits: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var deadline: Task<Void, Never>?
    private let service: String?
    private let peer: String?

    private struct Weak {
        weak var value: (any ChromiumReceiver)?
    }

    private init() {
        let identifier = Bundle.main.bundleIdentifier
        service = identifier.map { $0 + ".Engine" }
        peer = identifier.map { $0 + ".Engine.Browser" }
    }

    /// Starts only the signed service on explicit selection.
    ///
    /// No page or website request is created.
    func prepareForSelection() {
        guard Self.installed, session == nil, !retiring, connect() else { return }
        scheduleQuit(after: .seconds(12))
    }

    /// Whether a connection to the engine process is open.
    var running: Bool { session != nil }

    /// Asks a running engine to save its profiles and exit, and waits until it has.
    ///
    /// Chromium writes cookie changes to disk in batches. launchd stops an app's XPC services as
    /// soon as the app exits, so quitting without this can lose recent cookies. Sites that rotate
    /// sign-in cookies, such as Google, then sign out on the next launch. The engine saves cookies
    /// before closing its pages, and open pages end without a replay. The wait is asynchronous and
    /// bounded, so a stuck engine cannot hold up quitting.
    ///
    /// - Parameter limit: The longest wait for the engine to disconnect.
    func finish(within limit: Duration = .seconds(6)) async {
        guard session != nil else { return }
        idle?.cancel()
        idle = nil
        if !retiring {
            send(ChromiumMessage.quit)
            guard session != nil else { return }
            retiring = true
            version = nil
            boundTransition()
        }
        let ticket = UUID()
        let timeout = Task { [weak self] in
            do { try await Task.sleep(for: limit) } catch { return }
            self?.exits.removeValue(forKey: ticket)?.resume()
        }
        await withCheckedContinuation { exits[ticket] = $0 }
        timeout.cancel()
    }

    /// Retires an unused engine after a switch, allowing rapid reversals without launchd throttling.
    func releaseIfUnused() {
        guard receivers.isEmpty, erasures.isEmpty, session != nil, !retiring else { return }
        idle?.cancel()
        idle = nil
        scheduleQuit(after: max(.seconds(1), ContinuousClock.now.duration(to: earliestExit)))
    }

    /// Registers a page and starts the engine if needed.
    ///
    /// - Parameters:
    ///   - receiver: The page that owns `page`.
    ///   - page: A fresh identifier for this page.
    /// - Returns: False if the engine is missing or the connection was refused.
    func attach(_ receiver: any ChromiumReceiver, page: String) -> Bool {
        guard Self.installed, receivers.count < ChromiumMessage.maximumPages, connect() else { return false }
        idle?.cancel()
        idle = nil
        receivers[page] = Weak(value: receiver)
        return true
    }

    /// Unregisters a page after asking the engine to close it.
    ///
    /// - Parameter page: The identifier passed to ``attach(_:page:)``.
    func detach(page: String) {
        guard receivers.removeValue(forKey: page) != nil else { return }
        waiting.removeValue(forKey: page)?.resume()
        guard !retiring else { return }
        send(ChromiumMessage.close, page: page)
        scheduleQuit()
    }

    /// Waits for a previous engine to release its profiles before preparing a new request.
    ///
    /// - Parameter page: The newly attached page. Detaching it also ends the wait.
    func waitForRestart(page: String) async {
        guard retiring, receivers[page]?.value != nil, waiting[page] == nil else { return }
        await withCheckedContinuation { waiting[page] = $0 }
    }

    /// Sends a page message if the connection is still active.
    ///
    /// - Parameters:
    ///   - operation: One of the ``ChromiumMessage`` operations.
    ///   - page: The page identifier, or nil for an engine message.
    ///   - fill: Adds the message's values.
    func send(_ operation: String, page: String? = nil, _ fill: (inout XPCDictionary) -> Void = { _ in }) {
        guard let session, !retiring else { return }
        var message = XPCDictionary()
        message[ChromiumMessage.operation] = operation
        if let page { message[ChromiumMessage.page] = page }
        fill(&message)
        do { try session.send(message: message) } catch { end() }
    }

    /// Sends the current fail-closed proxy configuration for a Chromium request context.
    ///
    /// Does nothing if the engine process is not currently running.
    ///
    /// - Parameters:
    ///   - space: Chromium profile identifier (ordinary space UUID or ephemeral session UUID).
    ///   - isPrivate: Whether the context is memory-only (private window or isolated HTTP visit).
    ///   - config: Validated Chromium proxy and leak-prevention configuration.
    ///   - credentials: Optional in-memory credentials for configured proxy endpoints.
    func sendProxy(
        space: String,
        isPrivate: Bool,
        config: ChromiumProxyConfig,
        credentials: [(host: String, port: UInt16, credential: ProxyCredential)] = []
    ) {
        guard session != nil else { return }
        send(ChromiumMessage.proxy) { message in
            message["space"] = space
            message["private"] = isPrivate
            message["mode"] = config.mode
            if let pac = config.pacDataURL {
                message["pacUrl"] = pac
            }
            message["pacMandatory"] = config.pacMandatory
            message["webrtcPolicy"] = config.webRTCIPHandlingPolicy
            message["dohMode"] = config.dnsOverHTTPSMode
            message["builtInDns"] = config.builtInDNSClientEnabled
            message["blockMode"] = config.blockMode
            if !credentials.isEmpty {
                let list = xpc_array_create_empty()
                for item in credentials.prefix(64) {
                    var entry = XPCDictionary()
                    entry["host"] = item.host
                    entry["port"] = Int64(item.port)
                    entry["username"] = item.credential.username
                    entry["password"] = item.credential.password
                    entry.withUnsafeUnderlyingDictionary { xpc_array_append_value(list, $0) }
                }
                message["credentials"] = XPCArray(list)
            }
        }
    }

    /// Requests an exact host cookie removal or a confirmed reset of a saved profile.
    ///
    /// - Parameters:
    ///   - space: Profile or ephemeral session UUID.
    ///   - memory: Whether the profile is temporary.
    ///   - host: The exact site host, or nil only for a full saved-profile reset.
    /// - Returns: Whether CEF acknowledged cookie deletion or the saved directory is absent.
    func erase(space: String, memory: Bool, host: String?) async -> Bool {
        guard Self.installed, !retiring, UUID(uuidString: space) != nil, host != nil || !memory,
            !Task.isCancelled, erasures.count < 16, connect()
        else { return false }
        idle?.cancel()
        idle = nil
        let request = UUID().uuidString
        let timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.erasures.removeValue(forKey: request)?.resume(returning: false)
        }
        defer { timeout.cancel(); scheduleQuit() }
        return await withCheckedContinuation { continuation in
            erasures[request] = continuation
            send(host == nil ? ChromiumMessage.removeSpace : ChromiumMessage.eraseCookies) {
                $0["request"] = request
                $0["space"] = space
                $0["private"] = memory
                if let host { $0["host"] = host }
            }
        }
    }

    private func connect() -> Bool {
        if session != nil { return true }
        guard let service, let peer else { return false }
        do {
            let attempt = UUID()
            generation = attempt
            let connection = try XPCSession(
                xpcService: service, targetQueue: .main, options: .inactive,
                requirement: .isFromSameTeam(andMatchesSigningIdentifier: peer),
                incomingMessageHandler: { (message: XPCDictionary) -> XPCDictionary? in
                    // The session delivers on the main queue. Copy the message into Sendable values first.
                    let snapshot = ChromiumSnapshot(message)
                    MainActor.assumeIsolated {
                        let event = ChromiumEvent(snapshot)
                        let engine = ChromiumEngine.shared
                        guard engine.generation == attempt, !engine.retiring else { return }
                        engine.receive(event)
                    }
                    return nil
                },
                cancellationHandler: { _ in
                    Task { @MainActor in
                        if ChromiumEngine.shared.generation == attempt { ChromiumEngine.shared.end() }
                    }
                })
            try connection.activate()
            session = connection
            earliestExit = .now + .seconds(10)
        } catch {
            return false
        }
        boundTransition()
        send(ChromiumMessage.hello)
        guard session != nil else { return false }
        return true
    }

    private func receive(_ message: ChromiumEvent) {
        guard let operation = message.string(ChromiumMessage.operation, limit: 32) else { return }
        if operation == ChromiumMessage.erased {
            guard let id = message.string("request", limit: 36) else { return }
            erasures.removeValue(forKey: id)?.resume(returning: message.flag("ok") == true)
            return
        }
        if operation == ChromiumMessage.hello {
            deadline?.cancel()
            deadline = nil
            version = message.string("version", limit: 128)
            return
        }
        guard let page = message.string(ChromiumMessage.page, limit: ChromiumMessage.identifier),
            let receiver = receivers[page]?.value
        else { return }
        receiver.receive(operation, message)
    }

    private func end() {
        guard let ended = session else { return }
        generation = UUID()
        session = nil
        version = nil
        deadline?.cancel()
        deadline = nil
        idle?.cancel()
        idle = nil
        let requests = erasures
        erasures.removeAll()
        for reply in requests.values { reply.resume(returning: false) }
        ended.cancel(reason: "Plume closed its engine connection")
        let finished = exits
        exits.removeAll()
        defer { for continuation in finished.values { continuation.resume() } }
        if retiring {
            retiring = false
            let suspended = waiting
            waiting.removeAll()
            defer { for continuation in suspended.values { continuation.resume() } }
            guard !receivers.isEmpty else { return }
            if connect() {
                scheduleQuit()
                return
            }
        }
        let pages = receivers.values.compactMap(\.value)
        receivers.removeAll()
        for page in pages { page.engineEnded() }
    }

    private func scheduleQuit(after delay: Duration = .seconds(30)) {
        receivers = receivers.filter { $0.value.value != nil }
        guard receivers.isEmpty, erasures.isEmpty, idle == nil, session != nil, !retiring else { return }
        idle = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled else { return }
            self?.quitIfIdle()
        }
    }

    private func quitIfIdle() {
        guard receivers.isEmpty, erasures.isEmpty, session != nil, !retiring else { return }
        idle?.cancel()
        idle = nil
        send(ChromiumMessage.quit)
        guard session != nil else { return }
        // Cancelling locally would let launchd hand the next tab to a dying process.
        retiring = true
        version = nil
        boundTransition()
    }

    private func boundTransition() {
        deadline?.cancel()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.end()
        }
    }
}
