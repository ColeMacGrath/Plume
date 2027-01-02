import Foundation
import Observation

/// Manages device decisions and live grants in one space.
@Observable final class SitePanelModel: DeviceDelegate {
    private let clock: () -> ContinuousClock.Instant
    private let date: () -> Date
    private let store: (any LocationStore)?
    private let space: UUID
    private var loaded = false
    /// Whether saved choices can be inspected without another read.
    var locationReady: Bool { store == nil || loaded }
    private var grants = [String: LocationGrant]()
    @ObservationIgnored private var reading: Task<Bool, Never>?
    @ObservationIgnored private var writing: Task<Void, Never>?
    @ObservationIgnored private var resets = Set<String>()
    @ObservationIgnored private var deadline: Task<Void, Never>?
    @ObservationIgnored private var clockChanges: Task<Void, Never>?
    private struct Limit: Equatable {
        let instant: ContinuousClock.Instant
        let displayDate: Date
    }
    private var limits = [String: Limit]()
    @ObservationIgnored private var activeSites = [String: String]()
    /// Whether a location settings error prevents granting any further requests.
    private(set) var locationError = false
    /// Whether another persistent grant would exceed the storage limit.
    var locationLimitReached: Bool { grants.count >= 1024 }

    /// The three durations offered for a trusted top-level request.
    enum DurationChoice {
        /// This document only.
        case once
        /// Up to 24 hours from the choice.
        case day
        /// Until reset for this site and space.
        case forever
    }

    /// Creates a permission session without loading site data.
    ///
    /// - Parameters:
    ///   - space: The owning profile, random for an isolated memory-only session.
    ///   - store: The local grant service, absent for memory-only sessions.
    ///   - clock: The elapsed-time source for grant limits and repeated questions.
    ///   - date: Calendar time for persistent deadlines.
    init(
        space: UUID = UUID(), store: (any LocationStore)? = nil,
        clock: @escaping () -> ContinuousClock.Instant = { .now }, date: @escaping () -> Date = { .now }
    ) {
        self.space = space
        self.store = store
        self.date = date
        self.clock = clock
    }

    /// Cancels outstanding deadlines when the space goes away.
    isolated deinit {
        deadline?.cancel()
        clockChanges?.cancel()
        reading?.cancel()
    }

    func prepareLocation() async -> Bool {
        guard let store else { return true }
        if loaded { return !locationError }
        if reading == nil { loadGrants(store) }
        return await reading?.value ?? false
    }

    private func loadGrants(_ store: any LocationStore) {
        reading = Task {
            defer { reading = nil }
            do {
                let saved = try await store.read()
                let now = date()
                grants = saved.filter { !resets.contains($0.key) && $0.value.remaining(at: now) != 0 }
                resets.removeAll()
                loaded = true
                locationError = false
                scheduleExpiry()
                if grants.count != saved.count { persist() }
                return true
            } catch {
                locationError = true
                return false
            }
        }
    }

    /// Whether a grant read or save must settle before checking for a quit warning.
    var hasPendingLocationWork: Bool { reading != nil || writing != nil }

    /// Waits for pending location reads and writes before normal termination.
    func flushLocation() async {
        _ = await reading?.value
        while let writing { await writing.value }
    }

    /// Retries a failed save, or permits another read if the first load failed.
    func retryLocation() {
        guard locationError else { return }
        if loaded {
            persist()
        } else if let store, reading == nil {
            loadGrants(store)
        }
    }

    private func persist() {
        guard let store, loaded, writing == nil else { return }
        writing = Task {
            defer { writing = nil }
            while true {
                let snapshot = grants
                do {
                    try await store.save(snapshot)
                    locationError = false
                } catch {
                    locationError = true
                }
                if grants == snapshot { return }
            }
        }
    }

    private func key(_ site: String) -> String {
        LocalLocationStore.key(site, space: space)
    }

    /// Returns the site choice shared across documents.
    ///
    /// - Parameter site: The exact HTTPS authority.
    /// - Returns: The time limit or nil without a remembered grant.
    func grant(for site: String) -> LocationGrant? { grants[key(site)] }

    /// The expiry shown in the page controls and the Privacy pane in Settings.
    enum LocationDuration: Equatable {
        /// The end of a timed grant on the Mac's clock.
        case until(Date)
        /// A grant that stays in effect until reset.
        case untilReset
    }

    /// Returns the current duration for both location displays.
    ///
    /// - Parameter site: The exact HTTPS authority.
    /// - Returns: The effective duration, or nil without a remembered grant.
    func locationDuration(for site: String) -> LocationDuration? {
        let digest = key(site)
        switch grants[digest] {
        case .day: return limits[digest].map { .until($0.displayDate) }
        case .forever: return .untilReset
        case nil: return nil
        }
    }

    private func scheduleExpiry() {
        deadline?.cancel()
        deadline = nil
        let now = date()
        let instant = clock()
        var scheduled = [String: Limit]()
        for (digest, grant) in grants {
            guard let seconds = grant.remaining(at: now) else { continue }
            let limit = instant + .seconds(seconds)
            let end = min(limits[digest]?.instant ?? limit, limit)
            let remaining = instant.duration(to: end).components
            let interval = Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
            scheduled[digest] = Limit(instant: end, displayDate: now.addingTimeInterval(interval))
        }
        limits = scheduled
        guard let earliest = limits.values.lazy.map(\.instant).min() else {
            clockChanges?.cancel()
            clockChanges = nil
            return
        }
        if clockChanges == nil {
            let changes = NotificationCenter.default.notifications(named: .NSSystemClockDidChange)
            clockChanges = Task { [weak self] in
                for await _ in changes.map({ $0.name }) {
                    guard !Task.isCancelled else { return }
                    self?.expireLocations()
                }
            }
        }
        deadline = Task { [weak self] in
            do { try await Task.sleep(until: earliest) } catch { return }
            guard !Task.isCancelled else { return }
            self?.expireLocations()
        }
    }

    /// Ends expired watches after a sleep or clock change.
    func expireLocations() {
        guard !limits.isEmpty else { return }
        let now = date()
        let instant = clock()
        var changed = false
        for (digest, limit) in limits where limit.instant <= instant || grants[digest]?.remaining(at: now) == 0 {
            grants[digest] = nil
            if let site = activeSites.removeValue(forKey: digest) { endLocation(site) }
            changed = true
        }
        if changed { persist() }
        scheduleExpiry()
    }

    /// Resolves a typed site locally, without searching or loading it in a web view.
    ///
    /// - Parameter input: A host and optional port, or a complete HTTPS address.
    /// - Returns: Its normalized authority, or nil for invalid or non-HTTPS input.
    func locationAuthority(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= WebAddress.limit,
            let url = URL(string: text.contains("://") ? text : "https://" + text),
            url.scheme?.lowercased() == "https", let address = WebAddress(url)
        else { return nil }
        return DeviceRequest.authority(address)
    }

    /// Removes location access for one site without changing camera or microphone choices.
    ///
    /// - Parameter site: The normalized authority in this space.
    func forgetLocation(_ site: String) {
        let digest = key(site)
        if !loaded, let store {
            resets.insert(digest)
            if reading == nil { loadGrants(store) }
        }
        activeSites[digest] = nil
        if grants.removeValue(forKey: digest) != nil {
            scheduleExpiry()
            persist()
        }
        if question?.request.site == site, question?.request.resource == .location { finish(false) }
        endLocation(site)
    }

    private func endLocation(_ site: String) {
        for request in history[site] ?? [] where request.resource == .location { choices[request] = nil }
        history[site]?.removeAll { $0.resource == .location }
        if history[site]?.isEmpty == true { history[site] = nil }
        for page in pages.allObjects where page.locationSite == site { page.revokeLocation() }
    }

    private let pages = NSHashTable<PageNavigation>.weakObjects()
    /// Whether the quit warning covers the space's browser controls.
    ///
    /// Cancel unanswered prompts and stop capture before hiding the indicators.
    var showingQuitWarning = false {
        didSet {
            guard showingQuitWarning, !oldValue else { return }
            for page in pages.allObjects {
                if page.devices === self || page.hasCall {
                    cancel(page)
                    page.dismissPanels()
                    page.revoke()
                }
            }
        }
    }

    /// Ends location access only after all quit decisions have been confirmed.
    func endLocationSessions() {
        for page in pages.allObjects { page.revokeLocation() }
    }
    private var choices: [DeviceRequest: Bool] = [:]
    /// Answered devices in decision order, grouped by top-level site.
    private(set) var history: [String: [DeviceRequest]] = [:]

    /// Looks up the answer for an individual device.
    ///
    /// - Parameter request: The device and exact pair of sites.
    /// - Returns: True for a grant, false for a denial or nil for no choice.
    func decision(for request: DeviceRequest) -> Bool? {
        if request.resource == .location, !request.embedded, grant(for: request.site) != nil { return true }
        return choices[request]
    }

    /// Returns saved choices for the displayed page, including a restored grant before its first use.
    ///
    /// - Parameter page: The current tab with its transport evidence.
    /// - Returns: The site's decisions or nil when there are none to show.
    func savedEntries(for page: PageNavigation) -> [DeviceRequest]? {
        guard let site = page.secureSite else { return nil }
        let entries = history[site]
        guard !grants.isEmpty, grant(for: site) != nil,
            let request = DeviceRequest(
                location: page.location, origin: site, frame: site, embedded: false, resource: .location),
            choices[request] == nil
        else { return entries }
        return (entries ?? []) + [request]
    }

    private weak var presenting: PageNavigation?
    private var response: ((Bool) -> Void)?
    #if os(iOS)
        @ObservationIgnored private var waiting: Waiting?
    #endif
    /// When a site last asked for a device, only while that still keeps it from asking again.
    @ObservationIgnored private(set) var lastPrompt: [String: [DeviceRequest.Resource: ContinuousClock.Instant]] = [:]
    private static let pause = Duration.seconds(5)

    /// One presentation of a device request, even if another document asks for the same access.
    struct Prompt: Identifiable, Equatable {
        /// The identity retained by the controls until this question ends.
        let id = UUID()
        /// The site and capability key used for remembered choices.
        let request: DeviceRequest
    }

    /// A question visible only in the originating tab.
    private(set) var question: Prompt?

    /// Connects the currently displayed tab.
    ///
    /// - Parameter page: The visible tab's navigation state.
    func attach(_ page: PageNavigation) {
        pages.add(page)
        page.devices = self
    }

    /// Ends pending prompts on hide while preserving approved main-document calls.
    ///
    /// - Parameter page: The departing tab.
    func detach(_ page: PageNavigation) {
        cancel(page)
        page.devices = nil
        if !page.hasCall { page.revoke() }
    }

    /// Finds the question belonging to the visible tab.
    ///
    /// - Parameter page: The tab to check.
    /// - Returns: Its question, or nil when idle or presented elsewhere.
    func prompt(for page: PageNavigation) -> Prompt? {
        guard let question, presenting === page else { return nil }
        return question
    }

    #if os(iOS)
        /// A request that arrived with another one, as maps do for motion and location.
        private struct Waiting {
            let request: DeviceRequest
            let page: PageNavigation
            let reply: (Bool) -> Void
        }

        /// Keeps one request until the question on screen has an answer, if motion is one of the two.
        private func waits(_ request: DeviceRequest, on page: PageNavigation, reply: @escaping (Bool) -> Void) -> Bool {
            guard let question, presenting === page, waiting == nil, question.request.resource != request.resource,
                question.request.resource == .motion || request.resource == .motion
            else { return false }
            waiting = Waiting(request: request, page: page, reply: reply)
            return true
        }
    #endif

    func request(_ request: DeviceRequest, on page: PageNavigation, reply: @escaping (Bool) -> Void) {
        #if os(iOS)
            if waits(request, on: page, reply: reply) { return }
        #endif
        guard !showingQuitWarning, page.devices === self, page.secureSite == request.site, page.canAnswerDevice,
            question == nil
        else {
            reply(false)
            return
        }
        if request.resource == .location {
            guard !request.embedded, request.site == request.requester, !locationError, loaded || store == nil
            else {
                reply(false)
                return
            }
            if let grant = grant(for: request.site) {
                guard grant.remaining(at: date()) != 0, limits[key(request.site)].map({ $0.instant > clock() }) ?? true
                else {
                    forgetLocation(request.site)
                    reply(false)
                    return
                }
                rememberLocation(request)
                page.authorize(request)
                reply(true)
                return
            }
            if page.locationSite == request.site {
                reply(true)
                return
            }
        }
        let screen = request.resource == .screen
        if !screen {
            let capabilities = request.capabilities
            let saved = capabilities.compactMap { choices[$0] }
            if saved.contains(false) || saved.count == capabilities.count {
                reply(!saved.contains(false))
                return
            }
        }
        let now = clock()
        // Throttle each capability across frames without suppressing an independent microphone request.
        let pending = request.capabilities.filter { choices[$0] == nil }
        guard
            pending.allSatisfy({ capability in
                lastPrompt[request.site]?[capability.resource].map { now - $0 >= Self.pause } ?? true
            })
        else {
            reply(false)
            return
        }
        // A new question is rare enough to forget here which sites asked before.
        lastPrompt = lastPrompt.compactMapValues { times in
            let recent = times.filter { now - $0.value < Self.pause }
            return recent.isEmpty ? nil : recent
        }
        for capability in pending { lastPrompt[request.site, default: [:]][capability.resource] = now }
        presenting = page
        response = reply
        question = Prompt(request: request)
    }

    /// Applies a choice only to the page and question still on screen.
    ///
    /// - Parameters:
    ///   - prompt: The question the person saw.
    ///   - page: Its originating tab.
    ///   - allow: Whether to approve this screen request, remember device access, or allow location for the document.
    func answer(_ prompt: Prompt, on page: PageNavigation, allow: Bool) {
        guard presenting === page, question == prompt else { return }
        let request = prompt.request
        guard !showingQuitWarning, page.devices === self, page.secureSite == request.site, page.canAnswerDevice else {
            cancel(page)
            return
        }
        if request.resource == .screen {
            finish(allow)
            return
        }
        if request.resource == .location && allow {
            allowLocation(prompt, on: page, for: .once)
            return
        }
        if request.resource == .location { endLocation(request.site) }
        for capability in request.capabilities where choices[capability] == nil {
            choices[capability] = allow
            history[request.site, default: []].append(capability)
        }
        finish(allow)
    }

    private func rememberLocation(_ request: DeviceRequest) {
        if choices[request] == nil {
            history[request.site, default: []].append(request)
            choices[request] = true
            activeSites[key(request.site)] = request.site
        }
    }

    /// Allows the displayed main page after rechecking focus and trust.
    ///
    /// - Parameters:
    ///   - prompt: The exact question the person answered.
    ///   - page: The originating tab.
    ///   - duration: How long the permission may be reused.
    func allowLocation(_ prompt: Prompt, on page: PageNavigation, for duration: DurationChoice) {
        guard presenting === page, question == prompt, prompt.request.resource == .location else { return }
        let request = prompt.request
        guard !showingQuitWarning, !locationError, !request.embedded, page.devices === self,
            page.secureSite == request.site, page.canAnswerDevice
        else {
            finish(false)
            return
        }
        if duration != .once {
            guard !locationLimitReached else {
                finish(false)
                return
            }
            grants[key(request.site)] = duration == .day ? .day(start: date()) : .forever
            rememberLocation(request)
            scheduleExpiry()
            persist()
        }
        page.authorize(request)
        finish(true)
    }

    func cancel(_ page: PageNavigation) {
        #if os(iOS)
            if let waiting, waiting.page === page {
                self.waiting = nil
                waiting.reply(false)
            }
        #endif
        if presenting === page { finish(false) }
    }

    private func finish(_ allowed: Bool) {
        let reply = response
        response = nil
        presenting = nil
        question = nil
        reply?(allowed)
        #if os(iOS)
            guard question == nil, let waiting else { return }
            self.waiting = nil
            request(waiting.request, on: waiting.page, reply: waiting.reply)
        #endif
    }

    /// Checks whether this top-level site has saved decisions.
    ///
    /// - Parameter site: The site's normalized HTTPS authority.
    /// - Returns: Whether a reset would remove saved answers.
    func hasChoices(for site: String) -> Bool {
        history[site] != nil || (!grants.isEmpty && grant(for: site) != nil)
    }

    /// Forgets this site's answers across all its frames and stops ongoing capture.
    ///
    /// Resetting a saved camera or microphone choice allows an immediate new question.
    ///
    /// - Parameter site: The top-level site in this space.
    func reset(_ site: String) {
        forgetLocation(site)
        for key in history.removeValue(forKey: site) ?? [] {
            choices[key] = nil
            if key.resource == .microphone || key.resource == .camera {
                lastPrompt[site]?[key.resource] = nil
            }
        }
        if lastPrompt[site]?.isEmpty == true { lastPrompt[site] = nil }
        if question?.request.site == site { finish(false) }
        for page in pages.allObjects where page.secureSite == site {
            page.revoke()
        }
    }
}

#if DEBUG
    extension SitePanelModel {
        /// Starts the simulated permission question after the fixture is attached.
        ///
        /// - Parameter page: The selected simulated page.
        func simulatePermission(on page: PageNavigation) {
            guard CommandLine.arguments.contains("-uitest-permission") else { return }
            let active = CommandLine.arguments.contains("-uitest-reduced-permission")
            page.camera = active
            page.canAnswer = { true }
            if CommandLine.arguments.contains("-uitest-webkit-call"),
                let devices = DeviceRequest(
                    location: page.location, origin: "birds.example", frame: "birds.example",
                    embedded: false, resource: .both)
            {
                request(devices, on: page) { [weak page] allowed in
                    if allowed, let page, page.fixtureHardwareAccess != nil {
                        // The system refuses: -uitest-blocked <microphone or camera>.
                        Task { _ = await page.authorizeHardware(devices) }
                        return
                    }
                    if allowed, let page, page.beginCall(devices) { page.checkCapture(video: true, audio: true) }
                }
                return
            }
            #if !PLUME_STORE
                if CommandLine.arguments.contains("-uitest-screen"),
                    let screen = DeviceRequest(
                        location: page.location, origin: "birds.example", frame: "birds.example",
                        embedded: false, resource: .screen)
                {
                    page.engine = .chromium
                    request(screen, on: page) { [weak page] allowed in
                        if allowed, let page, page.beginCall(screen) { page.chromiumCapture(video: true, audio: false) }
                    }
                    return
                }
            #endif
            if CommandLine.arguments.contains("-uitest-location"),
                let location = DeviceRequest(
                    location: page.location, origin: "birds.example", frame: "birds.example",
                    embedded: false, resource: .location)
            {
                request(location, on: page) { _ in }
                if CommandLine.arguments.contains("-uitest-location-leave") {
                    page.panels.ask(site: location.site, kind: .leave, message: "") { _ in }
                }
                return
            }
            page.stopCapture = { [weak page] in
                page?.camera = false
                page?.microphone = false
            }
            guard
                let example = DeviceRequest(
                    location: page.location, origin: "birds.example",
                    frame: CommandLine.arguments.contains("-uitest-long-requester")
                        ? String(repeating: "calls.", count: 22) + "birds.example" : "calls.example",
                    embedded: true, resource: active ? .microphone : .both)
            else { return }
            request(example, on: page) { [weak page] allowed in
                if !active { page?.camera = allowed }
                page?.microphone = allowed
            }

        }
    }
#endif
