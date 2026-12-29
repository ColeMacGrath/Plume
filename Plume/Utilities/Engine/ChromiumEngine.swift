import Darwin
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

    /// Prepares to open again, because Plume is restarting the engine on purpose.
    func engineRestarting()
}

extension ChromiumReceiver {
    func engineRestarting() { engineEnded() }
}

/// One browsing profile inside the Chromium engine.
struct ChromiumContext: Equatable {
    /// The space or the temporary session that owns it.
    let space: String
    /// Whether it only exists in memory.
    let memory: Bool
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

    /// Names this run of the engine process, so nobody mistakes a new one for the one they prepared.
    private(set) var generation = UUID()
    /// The engine that already introduced itself.
    private var greeted: UUID?
    /// Names the extensions that Chromium may load, asked at every start of the engine.
    var approvals: () -> [ChromeApproval] = { ChromeStore.shared.approvals }
    private var session: XPCSession?
    private var receivers: [String: Weak] = [:]
    private var idle: Task<Void, Never>?
    private var restarting: Task<Void, Never>?
    private var earliestExit = ContinuousClock.now
    private var retiring = false
    private var waiting: [String: CheckedContinuation<Void, Never>] = [:]
    private var erasures: [String: CheckedContinuation<Bool?, Never>] = [:]
    private var exits: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var deadline: Task<Void, Never>?
    /// Hands the saved certificate list to an engine that just started.
    private var protection: Task<Void, Never>?
    /// The longest a page waits for that list, counted from the engine’s start.
    static let listLimit = Duration.seconds(1)
    private let service: String?
    private let peer: String?

    private struct Weak {
        weak var value: (any ChromiumReceiver)?
    }

    private init() {
        ChromeTabs.shared.deliver = { id, space, body in ChromiumEngine.shared.deliver(id, in: space, body) }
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

    /// Whether a restart would reload something on screen.
    var hasPages: Bool { session != nil && receivers.values.contains { $0.value != nil } }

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

    /// Restarts a running engine so it loads changed extensions, and reopens its pages.
    ///
    /// Pages keep their address and lose what was typed into them. Does nothing while the engine isn’t running.
    /// launchd holds back a service that quit within ten seconds of starting. Pages would stay blank for that time, so
    /// an engine that just started keeps running until then.
    func restart() {
        guard session != nil, !retiring else { return }
        restarting?.cancel()
        restarting = nil
        let wait = ContinuousClock.now.duration(to: earliestExit)
        guard wait <= .zero else {
            restarting = Task { [weak self] in
                do { try await Task.sleep(for: wait) } catch { return }
                guard !Task.isCancelled else { return }
                self?.restart()
            }
            return
        }
        prune()
        let pages = receivers.values.compactMap(\.value)
        idle?.cancel()
        idle = nil
        send(ChromiumMessage.quit)
        guard session != nil else { return }
        retiring = true
        version = nil
        boundTransition()
        for page in pages { page.engineRestarting() }
    }

    /// Hands a prepared extension to the engine, which loads it at its next start.
    ///
    /// - Parameters:
    ///   - id: The store identifier.
    ///   - folder: The prepared files, in a folder only this account can open.
    /// - Returns: Whether the engine checked and copied every file.
    func install(_ id: String, folder: URL) async -> Bool {
        let handle = unsafe open(folder.path(percentEncoded: false), O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard handle >= 0 else { return false }
        defer { Darwin.close(handle) }
        // A large extension takes a moment to check and copy.
        return await ask(ChromiumMessage.installExtension, within: .seconds(60)) {
            $0["extension"] = id
            $0.withUnsafeUnderlyingDictionary {
                unsafe xpc_dictionary_set_fd($0, ChromiumMessage.directory, handle)
            }
        }
    }

    /// Asks the engine to delete an extension and what it saved, at its next start.
    ///
    /// - Parameter id: The store identifier.
    /// - Returns: Whether the engine recorded the request.
    func uninstall(_ id: String) async -> Bool {
        await ask(ChromiumMessage.removeExtension, within: .seconds(15)) { $0["extension"] = id }
    }

    /// Tells open profiles what an extension may do from the engine’s next start.
    ///
    /// Does nothing while the engine isn’t running, because ``approvals`` brings the same choice to every start.
    ///
    /// - Parameters:
    ///   - id: The store identifier.
    ///   - choice: The person’s decisions.
    func choose(_ id: String, _ choice: ChromeChoice) async {
        guard running, let order = try? JSONEncoder().encode(choice.order),
            order.count <= ChromiumMessage.extensionBytes
        else { return }
        _ = await ask(ChromiumMessage.chooseExtension, within: .seconds(15)) {
            $0["extension"] = id
            Self.set(order, for: "choice", in: &$0)
        }
    }

    /// Restarts a running engine and waits until the old process has ended.
    ///
    /// After this no page or worker from before the change is left.
    func restartAndWait() async {
        guard session != nil else { return }
        let ticket = UUID()
        // launchd’s ten seconds, then the engine’s own limit for closing pages.
        let timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(35)) } catch { return }
            self?.exits.removeValue(forKey: ticket)?.resume()
        }
        await withCheckedContinuation {
            exits[ticket] = $0
            restart()
        }
        timeout.cancel()
    }

    private func ask(
        _ operation: String, within limit: Duration, _ fill: (inout XPCDictionary) -> Void
    ) async -> Bool {
        guard Self.installed, !retiring, !Task.isCancelled, erasures.count < 16, connect() else { return false }
        idle?.cancel()
        idle = nil
        defer { scheduleQuit() }
        return await answer(within: limit) { request in
            send(operation) {
                $0["request"] = request
                fill(&$0)
            }
        } == true
    }

    // Nil means that no answer came in time.
    private func answer(within limit: Duration, to ask: (String) -> Void) async -> Bool? {
        let request = UUID().uuidString
        let timeout = Task { [weak self] in
            do { try await Task.sleep(for: limit) } catch { return }
            self?.erasures.removeValue(forKey: request)?.resume(returning: nil)
        }
        defer { timeout.cancel() }
        return await withCheckedContinuation { continuation in
            erasures[request] = continuation
            ask(request)
        }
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

    /// Whether the engine is on its way out, so a message sent now would be lost.
    var isRestarting: Bool { retiring }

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

    /// Sends a profile the rules it must follow, which hold back every request until they arrive.
    ///
    /// Does nothing if the engine process is not currently running.
    ///
    /// - Parameters:
    ///   - policy: The rules and the passwords they need.
    ///   - context: The profile that must follow them.
    ///   - request: Names the answer that the engine sends once it has closed old connections.
    func send(_ policy: ChromiumPolicy, to context: ChromiumContext, request: String? = nil) {
        guard session != nil else { return }
        let config = policy.config
        send(ChromiumMessage.proxy) { message in
            message["space"] = context.space
            message["private"] = context.memory
            message["mode"] = config.mode
            if let pac = config.pacDataURL {
                message["pacUrl"] = pac
            }
            message["pacMandatory"] = config.pacMandatory
            message["webrtcPolicy"] = config.webRTCIPHandlingPolicy
            message["dohMode"] = config.dnsOverHTTPSMode
            message["builtInDns"] = config.builtInDNSClientEnabled
            message["blockMode"] = config.blockMode
            if let request { message["request"] = request }
            if !config.paths.isEmpty {
                let list = xpc_array_create_empty()
                for rule in config.paths { unsafe xpc_array_set_string(list, XPC_ARRAY_APPEND, rule.line) }
                message["paths"] = XPCArray(list)
            }
            if !policy.logins.isEmpty {
                let list = xpc_array_create_empty()
                for item in policy.logins.prefix(64) {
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

    /// Replaces the rules of a live profile and waits until its old connections are gone.
    ///
    /// An engine that doesn’t confirm is stopped, because it may still be using the old route.
    ///
    /// - Parameters:
    ///   - policy: The new rules.
    ///   - context: The profile that must follow them.
    func replace(_ policy: ChromiumPolicy, in context: ChromiumContext) async {
        guard session != nil, !retiring else { return }
        let run = generation
        defer { scheduleQuit() }
        let confirmed = await answer(within: .seconds(5)) { send(policy, to: context, request: $0) } == true
        if !confirmed, generation == run { await stop() }
    }

    /// Ends every page at once, then the engine, so no connection of a page or an extension is left.
    func stop() async {
        let open = receivers
        receivers.removeAll()
        for (page, receiver) in open {
            waiting.removeValue(forKey: page)?.resume()
            send(ChromiumMessage.close, page: page)
            receiver.value?.engineEnded()
        }
        await finish(within: .seconds(25))
    }

    /// Requests a confirmed reset of a saved profile.
    ///
    /// - Parameter space: The profile’s UUID.
    /// - Returns: Whether the saved directory is absent.
    func erase(space: String) async -> Bool {
        guard UUID(uuidString: space) != nil else { return false }
        return await ask(ChromiumMessage.removeSpace, within: .seconds(15)) { $0["space"] = space }
    }

    /// Empties what one open website stored in its profile, with every cookie it can read.
    ///
    /// Storage of other subdomains, cached files and connection rules stay until the whole profile is reset.
    ///
    /// - Parameters:
    ///   - address: The secure address the page shows now.
    ///   - page: The page’s identifier.
    /// - Returns: Whether Chromium confirmed the removal.
    func clear(_ address: URL, on page: String) async -> Bool {
        guard receivers[page]?.value != nil else { return false }
        return await ask(ChromiumMessage.clearSite, within: .seconds(15)) {
            $0[ChromiumMessage.page] = page
            $0["url"] = address.absoluteString
        }
    }

    /// Tells a running engine whether it may encrypt its address lookups.
    ///
    /// - Parameter allowed: The person’s choice. A new engine starts without it.
    func useSecureDNS(_ allowed: Bool) {
        send(ChromiumMessage.secureDNS) { $0["value"] = allowed }
    }

    /// Changes address lookups and asks what Chromium really uses.
    ///
    /// - Parameter allowed: The choice to apply.
    /// - Returns: False when a proxy rule keeps them off, or without an answer.
    func confirmSecureDNS(_ allowed: Bool) async -> Bool {
        await ask(ChromiumMessage.secureDNS, within: .seconds(15)) { $0["value"] = allowed }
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
                    // The session delivers on the main queue. Nothing is copied for a page that is gone.
                    let page: String? = message[ChromiumMessage.page]
                    guard MainActor.assumeIsolated({ ChromiumEngine.shared.expects(page, from: attempt) }) else {
                        return nil
                    }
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
        // Chromium starts only after this message. Without a list it loads no extension.
        let approved = (try? JSONEncoder().encode(approvals())) ?? Data()
        send(ChromiumMessage.hello) {
            if (1...ChromiumMessage.approvalBytes).contains(approved.count) {
                Self.set(approved, for: "extensions", in: &$0)
            }
        }
        useSecureDNS(SecureDNS.shared.enabled)
        guard session != nil else { return false }
        // The engine keeps messages that arrive while Chromium starts, so the list is the first thing it uses.
        protection = Task { await SecurityLists.shared.engineStarted() }
        return true
    }

    /// Waits until a new engine refuses the certificates on the saved list.
    ///
    /// Returns at once when there is no list or it is already in use. That takes about a tenth of a second after the
    /// engine is ready. A slow start delays a page by at most ``listLimit``, because Chromium still checks names, dates
    /// and issuers without the list.
    func waitForSecurityList() async { await protection?.value }

    /// Whether a message from this run of the engine still has someone to read it.
    private func expects(_ page: String?, from attempt: UUID) -> Bool {
        generation == attempt && !retiring && (page.map { receivers[$0]?.value != nil } ?? true)
    }

    private func receive(_ message: ChromiumEvent) {
        guard let operation = message.string(ChromiumMessage.operation, limit: 32) else { return }
        if operation == ChromiumMessage.erased {
            guard let id = message.string("request", limit: 36) else { return }
            erasures.removeValue(forKey: id)?.resume(returning: message.flag("ok") == true)
            return
        }
        if operation == ChromiumMessage.hello {
            // Each engine introduces itself once. A second report could hide what really runs.
            guard greeted != generation else { return }
            greeted = generation
            deadline?.cancel()
            deadline = nil
            version = message.string("version", limit: 128)
            struct Loaded: Decodable {
                let extensions: [String: String]
                let userScripts: Set<String>
            }
            // An engine that can’t say which extensions run can’t be trusted to keep the others out.
            guard let loaded = message.values.flatMap({ try? JSONDecoder().decode(Loaded.self, from: $0) }) else {
                Task { await stop() }
                return
            }
            ChromeStore.shared.engineStarted(running: loaded.extensions, scripting: loaded.userScripts)
            return
        }
        if operation == ChromiumMessage.extensionCall {
            answer(message)
            return
        }
        guard let page = message.string(ChromiumMessage.page, limit: ChromiumMessage.identifier),
            let receiver = receivers[page]?.value
        else { return }
        receiver.receive(operation, message)
    }

    private func answer(_ message: ChromiumEvent) {
        guard let id = message.integer("id", in: 1...Int64.max),
            let name = message.string("extension", limit: ChromiumMessage.identifier),
            let space = message.string("space", limit: ChromiumMessage.identifier),
            let method = message.string("method", limit: ChromiumMessage.identifier), let values = message.values
        else { return }
        let fromPage = message.flag("page") == true
        let attempt = generation
        Task {
            let reply = await ChromeTabs.shared.answer(method, values, from: name, in: space, page: fromPage)
            // A later engine counts its calls from the beginning again.
            guard generation == attempt else { return }
            send(ChromiumMessage.extensionReply) {
                $0["id"] = id
                Self.set(reply, for: "body", in: &$0)
            }
        }
    }

    /// Wakes an extension’s worker with an event.
    ///
    /// - Parameters:
    ///   - id: The extension.
    ///   - space: The saved profile whose copy of the extension should hear it.
    ///   - body: The event as JSON.
    func deliver(_ id: String, in space: String, _ body: Data) {
        guard body.count <= ChromiumMessage.extensionBytes else { return }
        send(ChromiumMessage.extensionEvent) {
            $0["extension"] = id
            $0["space"] = space
            Self.set(body, for: "body", in: &$0)
        }
    }

    /// What became of a certificate list on its way to Chromium.
    enum Delivery: Equatable {
        /// No engine was running, so the next one gets the list when it starts.
        case waiting
        /// The engine handed it over, and Chromium’s steps for reading it ended.
        case confirmed
        /// The engine couldn’t hand it over.
        case refused
        /// No answer came within ``ChromiumEngine/listLimit``. Chromium may still read it later.
        case late
    }

    /// Gives a running engine the certificates it must refuse.
    ///
    /// Returns once the engine answers, or after ``listLimit``. Pages then open either way.
    ///
    /// - Parameter list: The contents of a verified ``SecurityList``.
    /// - Returns: What the engine said.
    func use(_ list: SecurityList) async -> Delivery {
        guard running, !retiring else { return .waiting }
        defer { scheduleQuit() }
        let answer = await answer(within: Self.listLimit) { request in
            send(ChromiumMessage.securityList) {
                $0["request"] = request
                Self.set(list.bytes, for: "list", in: &$0)
            }
        }
        return answer.map { $0 ? .confirmed : .refused } ?? .late
    }

    private static func set(_ data: Data, for key: String, in message: inout XPCDictionary) {
        message.withUnsafeUnderlyingDictionary { dictionary in
            unsafe data.withUnsafeBytes { bytes in
                guard let start = bytes.baseAddress else { return }
                unsafe xpc_dictionary_set_data(dictionary, key, start, bytes.count)
            }
        }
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
        restarting?.cancel()
        restarting = nil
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
            prune()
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
        prune()
        guard receivers.isEmpty, erasures.isEmpty, idle == nil, session != nil, !retiring else { return }
        idle = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled else { return }
            self?.quitIfIdle()
        }
    }

    // A page that closed without saying so must not keep the engine, or start another one.
    private func prune() { receivers = receivers.filter { $0.value.value != nil } }

    private func quitIfIdle() {
        // This wait is over. A request that still runs starts another one when it ends.
        idle = nil
        guard receivers.isEmpty, erasures.isEmpty, session != nil, !retiring else { return }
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
