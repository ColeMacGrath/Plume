import Foundation
import Testing

@testable import Plume

/// Exercises the boundaries of web location grants without asking macOS for coordinates.
@MainActor struct LocationTests {
    private let site = "birds.example"
    private let profile = UUID()
    private let store = FakeLocationStore()

    @Test(arguments: [true, false], [PageQuestion.Kind.leave, .confirm, nil])
    func `A website panel owns Escape without revoking permission in another tab`(
        locationFirst: Bool, kind: PageQuestion.Kind?
    ) throws {
        var now = ContinuousClock.now
        let model = SitePanelModel { now }
        let (first, request) = try page(model)
        let (second, _) = try page(model)
        var ends = 0
        first.endLocationDocument = { ends += 1 }
        model.request(request, on: first) { allowed in #expect(allowed) }
        model.allowLocation(try #require(model.question), on: first, for: .once)
        try #require(first.locationSite == site)
        now += .seconds(6)
        var answers = [Bool]()
        var stale: SitePanelModel.Prompt?
        if locationFirst {
            model.request(request, on: second) { answers.append($0) }
            let presented = try #require(model.prompt(for: second))
            try #require(presented.request == request)
            stale = presented
        }
        if let kind {
            second.panels.ask(site: site, kind: kind, message: "") { value in #expect(value == nil) }
            try #require(second.panels.question?.kind == kind)
        } else {
            second.panels.offer(from: site, url: URL(string: "https://notes.example"))
            try #require(second.panels.popup != nil)
        }
        if !locationFirst { model.request(request, on: second) { answers.append($0) } }
        #expect(model.prompt(for: second) == nil)
        #expect(answers == [false])
        second.panels.cancel()
        if let stale { model.answer(stale, on: second, allow: false) }
        #expect(answers == [false])
        #expect(model.decision(for: request) == nil)
        #expect(first.locationSite == site)
        #expect(ends == 0)
    }

    @Test(arguments: [true, false])
    func `Quit checks expiry during a history save before deciding whether to warn`(writable: Bool) async throws {
        let key = LocalLocationStore.key(site, space: profile)
        let start = Date.now
        var date = start
        try await store.save([key: .day(start: start)])
        let permissions = SitePanelModel(space: profile, store: store, date: { date })
        try #require(await permissions.prepareLocation())
        try #require(permissions.grant(for: site) != nil)
        await store.allowWrites(writable)
        let history = LibraryModel(testing: { _ in
            date = start.addingTimeInterval(86401)
            permissions.expireLocations()
            #expect(permissions.hasPendingLocationWork)
        })
        let windows = WindowSessions(testing: ScriptPolicy(), history: history, permissions: permissions)
        history.record(try #require(AddressInput.destination(site)), title: "Birds")
        await windows.prepareToQuit()
        #expect(!permissions.hasPendingLocationWork)
        #expect(permissions.grant(for: site) == nil)
        #expect(permissions.locationError == !writable)
        #expect(await store.read().isEmpty == writable)
    }

    @Test func `A day grant expires and closes the document without another request or focus change`() async throws {
        let key = LocalLocationStore.key(site, space: profile)
        let start = Date.now
        var date = start
        try await store.save([key: .day(start: start)])
        let model = SitePanelModel(space: profile, store: store, date: { date })
        try #require(await model.prepareLocation())
        try #require(model.locationDuration(for: site) == .until(start.addingTimeInterval(86400)))
        let (tab, request) = try page(model)
        var stops = 0
        var stoppedAt: ContinuousClock.Instant?
        tab.endLocationDocument = {
            stops += 1
            stoppedAt = .now
        }
        model.request(request, on: tab) { allowed in #expect(allowed) }
        try #require(tab.locationSite == site)
        // Start the short real countdown only after the saved grant has a live document.
        date = start.addingTimeInterval(86398)
        let earliest = ContinuousClock.now + .seconds(2)
        model.expireLocations()
        try #require(stops == 0)
        try #require(tab.locationSite == site)
        let limit = ContinuousClock.now + .seconds(10)
        while stops == 0, .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        let ended = try #require(stoppedAt)
        #expect(ended >= earliest)
        #expect(ended <= limit)
        #expect(stops == 1)
        #expect(tab.locationSite == nil)
        #expect(model.grant(for: site) == nil)
        await model.flushLocation()
        #expect(await store.read().isEmpty)
    }

    @Test(arguments: [true, false])
    func `A later clock rollback cannot extend a running day grant`(query: Bool) async throws {
        let start = Date.now
        var date = start
        var elapsed = ContinuousClock.now
        let model = SitePanelModel(space: profile, store: store, clock: { elapsed }, date: { date })
        try #require(await model.prepareLocation())
        let (first, request) = try page(model)
        var answers = [Bool]()
        model.request(request, on: first) { answers.append($0) }
        model.allowLocation(try #require(model.question), on: first, for: .day)
        #expect(model.locationDuration(for: site) == .until(start.addingTimeInterval(86400)))
        elapsed += .seconds(43200)
        date = start.addingTimeInterval(39600)
        model.expireLocations()
        #expect(first.locationSite == site)
        #expect(model.locationDuration(for: site) == .until(start.addingTimeInterval(82800)))
        elapsed += .seconds(43200)
        date = start.addingTimeInterval(82800)
        if query {
            model.request(request, on: first) { answers.append($0) }
            #expect(answers == [true, false])
        } else {
            model.expireLocations()
        }
        #expect(first.locationSite == nil)
        #expect(model.locationDuration(for: site) == nil)
        await model.flushLocation()
        #expect(await store.read().isEmpty)
    }

    @Test func `Cancelling quit preserves hidden and visible documents and blocks new grants while covered`() throws {
        let model = SitePanelModel()
        let (first, request) = try page(model)
        let (second, _) = try page(model)
        var closed = 0
        first.endLocationDocument = { closed += 1 }
        second.endLocationDocument = { closed += 1 }
        var replies = [Bool]()
        model.request(request, on: first) { replies.append($0) }
        model.allowLocation(try #require(model.question), on: first, for: .forever)
        model.request(request, on: second) { replies.append($0) }
        model.detach(first)
        model.showingQuitWarning = true
        model.request(request, on: second) { replies.append($0) }
        #expect(replies == [true, true, false])
        model.showingQuitWarning = false
        #expect(first.locationSite == site)
        #expect(second.locationSite == site)
        #expect(closed == 0)
        model.reset(site)
        #expect(closed == 2)
    }

    private func page(_ model: SitePanelModel, host: String = "birds.example") throws -> (PageNavigation, DeviceRequest)
    {
        let page = PageNavigation()
        page.location = .web(try #require(AddressInput.destination(host)), secure: true)
        page.canAnswer = { true }
        model.attach(page)
        let request = try #require(
            DeviceRequest(
                location: page.location, origin: host, frame: host, embedded: false, resource: .location))
        return (page, request)
    }

    @Test func `A denial in another tab ends all single document grants for that site`() throws {
        var now = ContinuousClock.now
        let model = SitePanelModel { now }
        let (first, request) = try page(model)
        let (other, _) = try page(model)
        var stops = 0
        first.endLocationDocument = { stops += 1 }
        var replies = [Bool]()
        model.request(request, on: first) { replies.append($0) }
        model.allowLocation(try #require(model.question), on: first, for: .once)
        now += .seconds(6)
        model.request(request, on: other) { replies.append($0) }
        try #require(model.prompt(for: other)?.request == request)
        model.answer(try #require(model.question), on: other, allow: false)
        #expect(first.locationSite == nil)
        #expect(stops == 1)
        now += .seconds(6)
        model.request(request, on: first) { replies.append($0) }
        model.request(request, on: other) { replies.append($0) }
        #expect(replies == [true, false, false, false])
        #expect(model.decision(for: request) == false)
    }

    @Test func `Remembered sites are visible and revocable before first reuse`() async throws {
        let key = LocalLocationStore.key(site, space: profile)
        try await store.save([key: .forever])
        let model = SitePanelModel(space: profile, store: store)
        try #require(await model.prepareLocation())
        #expect(model.hasChoices(for: site))
        #expect(!model.hasChoices(for: "birds.example:8443"))
        #expect(model.locationAuthority(" BIRDS.example:443 ") == site)
        #expect(model.locationAuthority("https://birds.example:8443/news") == "birds.example:8443")
        #expect(model.locationAuthority("http://birds.example") == nil)
        #expect(model.locationAuthority("https://birds.example@example.org") == nil)
        #expect(model.locationAuthority("my query") == nil)
        model.forgetLocation(site)
        await model.flushLocation()
        #expect(!model.hasChoices(for: site))
        #expect(await store.read().isEmpty)
        let (tab, request) = try page(model)
        var replies = [Bool]()
        model.request(request, on: tab) { replies.append($0) }
        #expect(model.prompt(for: tab)?.request == request)
        model.cancel(tab)
        #expect(replies == [false])
    }

    @Test func `An unused day grant has one saved entry without authorizing the displayed page`() async throws {
        let key = LocalLocationStore.key(site, space: profile)
        let grant = LocationGrant.day(start: .now)
        try await store.save([key: grant])
        let model = SitePanelModel(space: profile, store: store)
        let (tab, request) = try page(model)
        #expect(model.savedEntries(for: tab) == nil)
        try #require(await model.prepareLocation())
        #expect(model.savedEntries(for: tab) == [request])
        #expect(model.decision(for: request) == true)
        #expect(model.grant(for: site) == grant)
        #expect(tab.locationSite == nil)
        model.request(request, on: tab) { allowed in #expect(allowed) }
        #expect(tab.locationSite == site)
        #expect(model.savedEntries(for: tab) == [request])
        model.reset(site)
        #expect(model.savedEntries(for: tab) == nil)
        await model.flushLocation()
    }

    @Test func `Unvisited day grants stop consuming capacity after restart and expiry`() async throws {
        var now = Date.now
        var grants = [String: LocationGrant]()
        for index in 0..<1024 {
            grants[LocalLocationStore.key("saved\(index).example", space: profile)] = .day(start: now)
        }
        try await store.save(grants)
        let model = SitePanelModel(space: profile, store: store, date: { now })
        try #require(await model.prepareLocation())
        #expect(model.locationLimitReached)
        now = now.addingTimeInterval(86400)
        model.expireLocations()
        await model.flushLocation()
        #expect(!model.locationLimitReached)
        #expect(await store.read().isEmpty)
    }

    @Test func `A reset before the first read removes only that site after reopening`() async throws {
        let hash = LocalLocationStore.key(site, space: profile)
        let alternate = LocalLocationStore.key("other.example", space: profile)
        try await store.save([hash: .forever, alternate: .forever])
        let model = SitePanelModel(space: profile, store: store)
        model.reset(site)
        await model.flushLocation()
        #expect(await store.read() == [alternate: .forever])
        let reopened = SitePanelModel(space: profile, store: store)
        let (page, other) = try page(reopened, host: "other.example")
        try #require(await reopened.prepareLocation())
        var granted = false
        reopened.request(other, on: page) { granted = $0 }
        #expect(granted)
        #expect(reopened.question == nil)
        #expect(page.locationSite == "other.example")
        reopened.showingQuitWarning = true
        #expect(page.locationSite == "other.example")
        reopened.endLocationSessions()
        #expect(page.locationSite == nil)
    }

    @Test func `One document has access without giving it to another tab or recording a grant`() async throws {
        let model = SitePanelModel(space: profile, store: store)
        try #require(await model.prepareLocation())
        let (first, request) = try page(model)
        let (second, _) = try page(model)
        var answers = [Bool]()
        model.request(request, on: first) { answers.append($0) }
        model.allowLocation(try #require(model.question), on: first, for: .once)
        model.request(request, on: first) { answers.append($0) }
        model.request(request, on: second) { answers.append($0) }
        #expect(answers == [true, true, false])
        #expect(second.locationSite == nil)
        #expect(first.locationSite == site)
        first.replacedDocument()
        #expect(first.locationSite == nil)
        await model.flushLocation()
        #expect(await store.read().isEmpty)
    }

    @Test(arguments: [false, true])
    func `The day limit survives a restart and resets existing watches on expiry or clock rollback`(rollback: Bool)
        async throws
    {
        var date = Date.now
        let start = date
        let original = SitePanelModel(space: profile, store: store, date: { date })
        try #require(await original.prepareLocation())
        let (first, request) = try page(original)
        var answers = [Bool]()
        original.request(request, on: first) { answers.append($0) }
        original.allowLocation(try #require(original.question), on: first, for: .day)
        await original.flushLocation()
        date = start.addingTimeInterval(86399)
        let elapsed = ContinuousClock.now + .seconds(86399)
        let model = SitePanelModel(space: profile, store: store, clock: { elapsed }, date: { date })
        try #require(await model.prepareLocation())
        let (next, _) = try page(model)
        var stopped = 0
        next.endLocationDocument = { stopped += 1 }
        model.request(request, on: next) { answers.append($0) }
        #expect(answers == [true, true])
        #expect(model.question == nil)
        #expect(next.locationSite == site)
        date = start.addingTimeInterval(rollback ? -1 : 86400)
        model.expireLocations()
        model.expireLocations()
        #expect(stopped == 1)
        #expect(next.locationSite == nil)
        #expect(!model.hasChoices(for: site))
        await model.flushLocation()
        #expect(await store.read().isEmpty)
    }

    @Test func `Reset removes the persistent grant and ends every matching document even in hidden tabs`() async throws
    {
        let model = SitePanelModel(space: profile, store: store)
        try #require(await model.prepareLocation())
        let (a, request) = try page(model)
        let (b, _) = try page(model)
        let (c, other) = try page(model, host: "birds.example:8443")
        var stops = 0
        a.endLocationDocument = { stops += 1 }
        b.endLocationDocument = { stops += 1 }
        var answers = [Bool]()
        model.request(request, on: a) { answers.append($0) }
        model.allowLocation(try #require(model.question), on: a, for: .forever)
        model.request(request, on: b) { answers.append($0) }
        model.detach(b)
        model.request(other, on: c) { answers.append($0) }
        #expect(model.question?.request == other)
        model.answer(try #require(model.question), on: c, allow: false)
        #expect(answers == [true, true, false])
        await model.flushLocation()
        #expect(await store.read().count == 1)
        await store.allowWrites(false)
        model.reset(site)
        #expect(stops == 2)
        #expect(model.decision(for: other) == false)
        await model.flushLocation()
        #expect(model.locationError)
        #expect(await store.read().count == 1)
        await store.allowWrites(true)
        model.retryLocation()
        await model.flushLocation()
        #expect(!model.locationError)
        #expect(await store.read().isEmpty)
    }

    @Test func `Subframes stale answers and lost trust never receive location access`() throws {
        let model = SitePanelModel()
        let (first, request) = try page(model)
        var replies = [Bool]()
        let frame = try #require(
            DeviceRequest(
                location: first.location, origin: site, frame: site, embedded: true, resource: .location))
        model.request(frame, on: first) { replies.append($0) }
        model.request(request, on: first) { replies.append($0) }
        #expect(model.question?.request == request)
        first.canAnswer = { false }
        model.allowLocation(try #require(model.question), on: first, for: .forever)
        #expect(replies == [false, false])
        #expect(model.grant(for: site) == nil)
        first.canAnswer = { true }
        first.authorize(request)
        var stops = 0
        first.endLocationDocument = { stops += 1 }
        first.location = .web(try #require(AddressInput.destination(site)), secure: false)
        #expect(stops == 1)
        #expect(first.locationSite == nil)
    }

    @Test func `Disk grants are bounded isolated and refuse corrupt or transplanted data`() async throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = LocalLocationStore(space: profile, directory: dir)
        let other = UUID()
        let second = LocalLocationStore(space: other, directory: dir)
        #expect(try await first.read().isEmpty)
        let key = LocalLocationStore.key(site, space: profile)
        #expect(key != LocalLocationStore.key(site, space: other))
        try await first.save([key: .forever])
        #expect(try await first.read() == [key: .forever])
        #expect(try await second.read().isEmpty)
        let file = dir.appending(path: "Location-\(profile.uuidString).json")
        let data = try Data(contentsOf: file)
        #expect(data.range(of: Data(site.utf8)) == nil)
        #expect(data.range(of: Data(key.utf8)) == nil)
        #expect(data.range(of: Data("forever".utf8)) == nil)
        var altered = data
        altered[altered.endIndex - 1] ^= 1
        try altered.write(to: file)
        await #expect(throws: CocoaError.self) { try await first.read() }
        let legacy = """
            {"space":"\(profile.uuidString)","grants":{"\(key)":{"forever":{}}}}
            """
        try Data(legacy.utf8).write(to: file)
        #expect(try await first.read().isEmpty)
        try data.write(to: dir.appending(path: "Location-\(other.uuidString).json"))
        await #expect(throws: CocoaError.self) { try await second.read() }
        try Data(repeating: 1, count: 262145).write(to: file)
        await #expect(throws: CocoaError.self) { try await first.read() }
    }

    @Test func `Permission icons take the place of extension buttons in the narrow row`() throws {
        let model = SitePanelModel()
        let (page, request) = try page(model)
        let rules = ScriptPolicy.preview(available: true, failure: nil)
        page.scripts = rules
        #expect(page.permissionIcons(remembered: false) == 0)
        #expect(page.permissionIcons(remembered: true) == 1)
        page.authorize(request)
        #expect(page.permissionIcons(remembered: true) == 1)
        page.camera = true
        page.microphone = true
        #expect(page.permissionIcons(remembered: false) == 3)
        #expect((0...3).map { ChromeButtons.room(beside: $0) } == [1, 0, 0, 0])
        withExtendedLifetime(rules) {}
    }
}
