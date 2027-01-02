import Foundation

/// Shares the Mac's position with one document in either engine, for as long as the person allows it.
///
/// The engines never read the position themselves. They only pass on that a page wants it, and Plume sends each reading
/// after its usual question. A request waits until the person can see and answer it.
final class SiteLocation {
    /// The document that asked, named by the engine rather than by the page.
    private struct Asker: Equatable {
        let id: String
        let site: String
        var precise: Bool
    }

    private unowned let status: PageNavigation
    private let source: any PositionSource
    private let send: (_ document: String, _ site: String, _ answer: Answer) -> Void
    private var asker: Asker?
    private var allowed = false
    /// The person's agreement, which never passes to a later document.
    private struct Approval {
        let document: String
        let site: String
    }
    private var approval: Approval?
    /// Whether this page's question is on screen.
    private var showing = false
    private var asking: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    private var focus: Task<Void, Never>?
    private var hidden = false
    private var covered = false

    /// What the document learns.
    enum Answer: Equatable {
        /// The person agreed, and a reading follows.
        case allowed
        /// A reading, or a reason there is none.
        case update(PositionUpdate)
    }

    /// Connects a page's location calls to Plume's permission questions.
    ///
    /// - Parameters:
    ///   - status: The page that shows the question. It must outlive this object.
    ///   - source: Where positions come from.
    ///   - send: Delivers an answer to one document, which the engine checks again.
    init(
        status: PageNavigation, source: any PositionSource,
        send: @escaping (_ document: String, _ site: String, _ answer: Answer) -> Void
    ) {
        self.status = status
        self.source = source
        self.send = send
    }

    isolated deinit { end() }

    /// The Mac itself, or a made-up place while Plume runs its own interface tests.
    static var source: any PositionSource {
        #if DEBUG
            // A test refuses like the system: -uitest-blocked location.
            if UserDefaults.standard.string(forKey: "uitest-blocked") == "location" {
                return FixturePosition(first: .denied)
            }
            if CommandLine.arguments.contains(where: { $0.hasPrefix("-uitest") }) {
                return FixturePosition(first: FixturePosition.island.map(PositionUpdate.position))
            }
        #endif
        return MacPosition()
    }

    /// Whether a document is waiting for an answer or receiving the position.
    var isActive: Bool { asker != nil }

    /// Handles a document that needs the position, or changes how exactly it needs it.
    ///
    /// - Parameters:
    ///   - document: The engine's random name for the document.
    ///   - site: The document's own HTTPS authority.
    ///   - precise: Whether the page asked for the best accuracy.
    func start(document: String, site: String, precise: Bool) {
        if asker?.id == document, asker?.site == site {
            guard asker?.precise != precise else { return }
            asker?.precise = precise
            if allowed { watch() }
            return
        }
        end()
        // A page can ask before Plume hears that it replaced the approved one, such as after a reload.
        if approval?.document != document {
            approval = nil
            status.forgetLocation()
        }
        asker = Asker(id: document, site: site, precise: precise)
        // A page can ask before Plume has checked it, or in a window behind another one.
        let changes = NotificationCenter.default.notifications(named: FrontWindow.changed)
        focus = Task { [weak self] in
            for await _ in changes.map({ _ in }) { self?.ask() }
        }
        ask()
    }

    /// Handles a document that no longer needs the position.
    ///
    /// - Parameter document: The engine's name for the document.
    func stop(document: String) {
        guard asker?.id == document else { return }
        end()
        // Nobody is left to receive an answer.
        if showing { status.devices?.cancel(status) }
    }

    /// Shows the question once the page is verified, visible and free to ask.
    func ask() {
        guard let asker, !allowed, asking == nil, status.canAnswerDevice, status.secureSite == asker.site,
            status.scripts != nil, status.runningScripts, let presenter = status.devices,
            let request = DeviceRequest(
                location: status.location, origin: asker.site, frame: asker.site, embedded: false, resource: .location)
        else { return }
        asking = Task { [weak self, weak presenter] in
            let ready = await presenter?.prepareLocation() == true
            guard let self, let presenter, !Task.isCancelled else { return }
            guard ready else { return refuse() }
            guard status.canAnswerDevice, status.devices === presenter else {
                asking = nil
                return
            }
            showing = true
            let agreed = await withCheckedContinuation { reply in
                presenter.request(request, on: status) { reply.resume(returning: $0) }
            }
            showing = false
            guard !Task.isCancelled else { return }
            guard agreed, status.canAnswerDevice, status.devices === presenter, status.locationSite == asker.site
            else { return refuse() }
            asking = nil
            focus?.cancel()
            allowed = true
            approval = Approval(document: asker.id, site: asker.site)
            send(asker.id, asker.site, .allowed)
            watch()
        }
    }

    /// Stops the hardware while nobody can see the page.
    ///
    /// - Parameters:
    ///   - hidden: Whether another tab is selected, or nil if unchanged.
    ///   - covered: Whether the window can't be seen, or nil if unchanged.
    func show(hidden: Bool? = nil, covered: Bool? = nil) {
        let before = self.hidden || self.covered
        self.hidden = hidden ?? self.hidden
        self.covered = covered ?? self.covered
        guard before != (self.hidden || self.covered) else { return }
        if allowed { watch() } else { ask() }
    }

    /// Tells the document that it lost access, then forgets it.
    ///
    /// A page that got its reading and stopped asking has to learn it too, or it goes on using that reading.
    func refuse() {
        guard let lost = asker.map({ ($0.id, $0.site) }) ?? approval.map({ ($0.document, $0.site) }) else { return }
        end()
        approval = nil
        send(lost.0, lost.1, .update(.denied))
    }

    /// Refuses a question that a new navigation left behind.
    ///
    /// A document that is still open keeps its access.
    func leave() {
        if asker != nil, !allowed { refuse() }
    }

    /// Forgets the document that another one just replaced.
    ///
    /// The new document can ask before Plume hears that it opened, so a question that hasn't been shown stays.
    func replaced() {
        if allowed || asking != nil { end() }
        approval = nil
    }

    /// Stops the hardware and forgets the document without telling it.
    func end() {
        asker = nil
        allowed = false
        for task in [asking, watching, focus] { task?.cancel() }
        asking = nil
        watching = nil
        focus = nil
    }

    private func watch() {
        watching?.cancel()
        watching = nil
        guard let asker, allowed, !hidden, !covered else { return }
        let updates = source.updates(precise: asker.precise)
        watching = Task { [weak self] in
            for await update in updates {
                guard let self, !Task.isCancelled else { return }
                // The grant belongs to the page. Anything that ended it must also end the readings.
                guard status.locationSite == asker.site, status.secureSite == asker.site else { return refuse() }
                if update == .denied {
                    status.refusedLocation()
                    return refuse()
                }
                send(asker.id, asker.site, .update(update))
            }
        }
    }
}
