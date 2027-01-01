import AVFoundation
import Testing
@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Exercises permission lifetimes without hardware or remote content.
@MainActor struct SitePanelTests {
    private let model = SitePanelModel()
    private let page = PageNavigation()
    private let site = "example.com"

    private func setup(_ resource: DeviceRequest.Resource = .camera, frame: String? = nil) throws -> DeviceRequest {
        let url = try #require(URL(string: "https://example.com"))
        page.location = .web(try #require(WebAddress(url)), secure: true)
        page.canAnswer = { true }
        model.attach(page)
        return try #require(
            DeviceRequest(
                location: page.location, origin: site, frame: frame ?? site,
                embedded: frame != nil, resource: resource))
    }

    @Test(arguments: [DeviceRequest.Resource.location, .both, .screen], [true, false])
    func `A previous question cannot answer an identical request after navigation`(
        resource: DeviceRequest.Resource, allow: Bool
    ) throws {
        let request = try setup(resource)
        var now = ContinuousClock.now
        let session = SitePanelModel { now }
        session.attach(page)
        var answers = [Bool]()
        session.request(request, on: page) { answers.append($0) }
        let previous = try #require(session.prompt(for: page))
        page.location = .web(try #require(AddressInput.destination("example.com/next")), secure: true)
        page.replacedDocument()
        try #require(answers == [false])
        now += .seconds(6)
        session.request(request, on: page) { answers.append($0) }
        let current = try #require(session.prompt(for: page))
        #expect(previous.request == current.request)
        #expect(previous.id != current.id)
        if resource == .location && allow {
            session.allowLocation(previous, on: page, for: .once)
            session.allowLocation(previous, on: page, for: .day)
            session.allowLocation(previous, on: page, for: .forever)
        } else {
            session.answer(previous, on: page, allow: allow)
        }
        #expect(answers == [false])
        #expect(session.prompt(for: page) == current)
        #expect(!session.hasChoices(for: site))
        #expect(page.locationSite == nil)
        session.answer(current, on: page, allow: !allow)
        #expect(answers == [false, !allow])
    }

    @Test func `A site that asked long ago leaves no trace`() throws {
        var now = ContinuousClock.now
        let session = SitePanelModel { now }
        page.canAnswer = { true }
        session.attach(page)
        for site in ["birds.example", "nests.example", "coast.example"] {
            page.location = .web(try #require(AddressInput.destination(site)), secure: true)
            let request = try #require(
                DeviceRequest(location: page.location, origin: site, frame: site, embedded: false, resource: .camera))
            session.request(request, on: page) { _ in }
            session.answer(try #require(session.prompt(for: page)), on: page, allow: false)
            #expect(Array(session.lastPrompt.keys) == [site])
            session.reset(site)
            #expect(session.lastPrompt.isEmpty)
            session.request(request, on: page) { _ in }
            session.cancel(page)
            now += .seconds(6)
        }
    }

    /// A meeting site rewrites its address while its own question is open.
    @Test(arguments: [DeviceRequest.Resource.microphone, .both])
    func `An address change in the same document keeps the question`(resource: DeviceRequest.Resource) throws {
        let request = try setup(resource)
        var answers = [Bool]()
        model.request(request, on: page) { answers.append($0) }
        let question = try #require(model.question)
        page.location = .web(try #require(AddressInput.destination("example.com/lobby")), secure: true)
        #expect(model.prompt(for: page) == question)
        #expect(answers.isEmpty)
        model.answer(question, on: page, allow: true)
        #expect(answers == [true])
        page.location = .web(try #require(AddressInput.destination("other.example")), secure: true)
        #expect(model.question == nil)
    }

    /// The question ends as soon as the site or its transport evidence changes.
    @Test(arguments: ["other.example", "example.com"])
    func `Another site or lost trust ends the question`(host: String) throws {
        let request = try setup(.microphone)
        var answers = [Bool]()
        model.request(request, on: page) { answers.append($0) }
        page.location = .web(try #require(AddressInput.destination(host + "/next")), secure: host == "other.example")
        #expect(model.question == nil)
        #expect(answers == [false])
    }

    #if os(macOS)
        /// A macOS prompt belongs to another process, so Plume isn't active when its answer arrives.
        @Test(arguments: [true, false])
        func `A macOS approval waits for the window to become key again`(returns: Bool) async throws {
            let request = try setup(.microphone)
            let page = page
            let window = NSWindow()
            let allowed = await page.authorizeHardware(request) { _ in
                page.canAnswer = { false }
                Task {
                    try? await Task.sleep(for: .milliseconds(120))
                    if returns { page.canAnswer = { true } } else { page.replacedDocument() }
                    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
                }
                return true
            }
            #expect(allowed == returns)
        }
    #endif

    @Test(arguments: [true, false])
    func `Decisions stay in one space until reset`(allow: Bool) throws {
        let request = try setup()
        var now = ContinuousClock.now
        let model = SitePanelModel { now }
        model.attach(page)
        var answers = [Bool]()
        model.request(request, on: page) { answers.append($0) }
        #expect(model.prompt(for: page)?.request == request)
        model.answer(try #require(model.question), on: page, allow: allow)
        now += .seconds(6)
        #expect(model.decision(for: request) == allow)
        model.request(request, on: page) { answers.append($0) }
        #expect(answers == [allow, allow])
        let separate = SitePanelModel()
        let other = PageNavigation()
        other.location = page.location
        other.canAnswer = { true }
        separate.attach(other)
        separate.request(request, on: other) { answers.append($0) }
        #expect(separate.prompt(for: other)?.request == request)
        separate.detach(other)
        #expect(answers.last == false)
        #expect(model.hasChoices(for: site))
        if allow { page.authorize(request) }
        var stopped = false
        page.stopCapture = { stopped = true }
        model.reset(site)
        #expect(stopped == allow)
        #expect(!model.hasChoices(for: site))
        #expect(model.decision(for: request) == nil)
        now += .seconds(6)
        model.request(request, on: page) { answers.append($0) }
        try #require(model.prompt(for: page)?.request == request)
        #expect(answers == [allow, allow, false])
        model.answer(try #require(model.question), on: page, allow: !allow)
        #expect(answers == [allow, allow, false, !allow])
        #expect(model.decision(for: request) == !allow)
    }

    @Test(arguments: [DeviceRequest.Resource.microphone, .camera])
    func explicitResetAllowsImmediateRetry(_ resource: DeviceRequest.Resource) throws {
        let request = try setup(resource)
        let now = ContinuousClock.now
        let session = SitePanelModel { now }
        session.attach(page)
        var replies = [Bool]()
        session.request(request, on: page) { replies.append($0) }
        let original = try #require(session.question)
        session.answer(original, on: page, allow: false)
        session.request(request, on: page) { replies.append($0) }
        #expect(replies == [false, false])
        session.reset(site)
        #expect(session.question == nil)
        session.request(request, on: page) { replies.append($0) }
        let retry = try #require(session.question)
        #expect(retry.id != original.id)
        session.answer(original, on: page, allow: true)
        #expect(session.question == retry)
        session.cancel(page)
        session.request(request, on: page) { replies.append($0) }
        #expect(session.question == nil)
        #expect(replies == [false, false, false, false])
    }

    @Test func systemDenialAndRetry() async throws {
        let microphone = try setup(.microphone)
        var types = [AVMediaType]()
        let denied = await page.authorizeHardware(microphone) {
            types.append($0); return false
        }
        #expect(!denied && page.systemDenial == .microphone)
        #expect(!page.hasCall && !page.cameraAccess && !page.microphoneAccess)
        let granted = await page.authorizeHardware(microphone) {
            types.append($0); return true
        }
        #expect(granted && page.systemDenial == nil)
        #expect(types == [.audio, .audio])
        let stale = await page.authorizeHardware(microphone) { _ in
            page.replacedDocument(); return true
        }
        #expect(!stale)
    }

    #if os(macOS)
        private var frontWindow: NSWindow? { NSWindow() }
    #else
        private var frontWindow: AnyObject? { nil }
    #endif

    /// The system’s own question takes the focus, so the first refusal arrives while Plume can’t answer yet.
    @Test func `A refusal in the system’s own question is explained once Plume is back`() async throws {
        let microphone = try setup(.microphone)
        var isAway = false
        page.canAnswer = { !isAway }
        // Parts of macOS that listen too expect a real window.
        let window = frontWindow
        let allowed = await page.authorizeHardware(microphone) { _ in
            isAway = true
            Task {
                // Plume starts to wait first, like in the app.
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                isAway = false
                NotificationCenter.default.post(name: FrontWindow.changed, object: window)
            }
            return false
        }
        #expect(!allowed && page.systemDenial == .microphone)
        #expect(!page.microphoneAccess)
    }

    /// A site that asks again after a notice left is news, even for the same device.
    @Test func `Every refusal counts`() async throws {
        let camera = try setup(.camera)
        #expect(page.systemDenials == 0)
        for count in 1...2 {
            _ = await page.authorizeHardware(camera) { _ in false }
            #expect(page.systemDenials == count)
        }
        page.replacedDocument()
        #expect(page.systemDenial == nil && page.systemDenials == 2)
    }

    @Test func cameraDenialDoesNotSuppressMicrophone() throws {
        let camera = try setup(.camera)
        let microphone = try setup(.microphone)
        var answers = [Bool]()
        model.request(camera, on: page) { answers.append($0) }
        model.answer(try #require(model.question), on: page, allow: false)
        model.request(microphone, on: page) { answers.append($0) }
        let question = try #require(model.question)
        #expect(question.request == microphone)
        model.answer(question, on: page, allow: true)
        #expect(answers == [false, true])
        #expect(model.decision(for: camera) == false)
        #expect(model.decision(for: microphone) == true)
    }

    @Test func screenConsentIsSeparateAndSingleUse() throws {
        let devices = try setup(.both)
        let screen = try setup(.screen)
        #expect(
            DeviceRequest(location: page.location, origin: site, frame: site, embedded: true, resource: .screen) == nil)
        var now = ContinuousClock.now
        let session = SitePanelModel { now }
        session.attach(page)
        var replies = [Bool]()
        for request in [devices, screen] {
            session.request(request, on: page) { replies.append($0) }
            session.answer(try #require(session.question), on: page, allow: true)
        }
        #expect(replies == [true, true])
        #expect(session.decision(for: screen) == nil)
        #expect(session.history[site] == devices.capabilities)
        now += .seconds(6)
        session.request(screen, on: page) { replies.append($0) }
        let prompt = try #require(session.question)
        page.canAnswer = { false }
        session.answer(prompt, on: page, allow: true)
        #expect(replies == [true, true, false])
        #expect(session.decision(for: screen) == nil)
    }

    @Test func `Idle navigation and disappearance send no capture commands`() throws {
        _ = try setup()
        var stops = 0
        page.stopCapture = { stops += 1 }
        page.revoke()
        model.detach(page)
        page.reset()
        #expect(stops == 0)
    }

    @Test func `The main page and its same-origin frame can have opposite answers`() throws {
        let main = try setup()
        let embedded = try setup(frame: site)
        var now = ContinuousClock.now
        let session = SitePanelModel { now }
        session.attach(page)
        var answers = [Bool]()
        session.request(main, on: page) { answers.append($0) }
        session.answer(try #require(session.question), on: page, allow: true)
        now += .seconds(6)
        session.request(embedded, on: page) { answers.append($0) }
        #expect(session.question?.request == embedded)
        session.answer(try #require(session.question), on: page, allow: false)
        #expect(session.history[site] == [main, embedded])
        #expect(session.decision(for: main) == true)
        #expect(session.decision(for: embedded) == false)
        #expect(answers == [true, false])
    }

    @Test func `A combined decision also governs individual devices`() throws {
        let combined = try setup(.both)
        let camera = try setup(.camera)
        let microphone = try setup(.microphone)
        var answers = [Bool]()
        model.request(combined, on: page) { answers.append($0) }
        model.answer(try #require(model.question), on: page, allow: true)
        model.request(camera, on: page) { answers.append($0) }
        model.request(microphone, on: page) { answers.append($0) }
        #expect(answers == [true, true, true])
    }

    @Test(arguments: [DeviceRequest.Resource.camera, .microphone], [true, false])
    func `A single decision never grants both devices`(resource: DeviceRequest.Resource, allow: Bool) throws {
        let first = try setup(resource)
        let other = try setup(resource == .camera ? .microphone : .camera)
        let both = try setup(.both)
        var now = ContinuousClock.now
        let session = SitePanelModel { now }
        session.attach(page)
        var answers = [Bool]()
        session.request(first, on: page) { answers.append($0) }
        session.answer(try #require(session.question), on: page, allow: allow)
        now += .seconds(6)
        session.request(both, on: page) { answers.append($0) }
        if allow {
            try #require(session.prompt(for: page)?.request == both)
            #expect(answers == [true])
            session.answer(try #require(session.question), on: page, allow: false)
            #expect(session.decision(for: other) == false)
        } else {
            #expect(session.prompt(for: page) == nil)
            #expect(session.decision(for: other) == nil)
        }
        #expect(answers == [allow, false])
        #expect(session.decision(for: first) == allow)
        now += .seconds(6)
        session.request(both, on: page) { answers.append($0) }
        #expect(answers == [allow, false, false])
        #expect(session.question == nil)
    }

    @Test func `A hidden or detached page cannot obtain a remembered grant`() throws {
        let request = try setup()
        var results = [Bool]()
        model.request(request, on: page) { results.append($0) }
        model.answer(try #require(model.question), on: page, allow: true)
        page.canAnswer = { false }
        model.request(request, on: page) { results.append($0) }
        model.detach(page)
        page.canAnswer = { true }
        model.request(request, on: page) { results.append($0) }
        #expect(results == [true, false, false])
        #expect(model.question == nil)
    }

    @Test func `Reset also stops late capture in another visible window`() throws {
        let request = try setup()
        let second = PageNavigation()
        second.location = page.location
        model.attach(second)
        var stops = 0
        second.stopCapture = { stops += 1 }
        second.authorize(request)
        second.checkCapture(video: true, audio: false)
        #expect(stops == 0)
        model.reset(site)
        #expect(stops == 1)
        second.checkCapture(video: true, audio: false)
        #expect(stops == 2)
    }

    @Test func `A mismatched page or insecure origin cannot request capture`() throws {
        let request = try setup()
        let url = try #require(URL(string: "https://example.com"))
        let address = try #require(WebAddress(url))
        #expect(
            DeviceRequest(
                location: .web(address, secure: false), origin: site, frame: site,
                embedded: false, resource: .camera) == nil)
        #expect(
            DeviceRequest(
                location: page.location, origin: "example.com:9443", frame: site,
                embedded: true, resource: .microphone) == nil)
        #expect(
            DeviceRequest(
                location: page.location, origin: site, frame: "other.example",
                embedded: false, resource: .camera) == nil)
        page.location = .local
        var result: Bool?
        model.request(request, on: page) { result = $0 }
        #expect(result == false)
    }

    @Test func `Embedded access cannot be reused by another frame and repeats are blocked`() throws {
        let request = try setup(.both, frame: "calls.example:8443")
        let other = try setup(.both, frame: "calls.example")
        var now = ContinuousClock.now
        let model = SitePanelModel { now }
        model.attach(page)
        var answers = [Bool]()
        model.request(request, on: page) { answers.append($0) }
        model.request(request, on: page) { answers.append($0) }
        #expect(model.question?.request.requester == "calls.example:8443")
        #expect(model.question?.request.site == site)
        model.answer(try #require(model.question), on: page, allow: true)
        model.request(other, on: page) { answers.append($0) }
        #expect(answers == [false, true, false])
        #expect(model.question == nil)
        now += .seconds(6)
        model.request(other, on: page) { answers.append($0) }
        #expect(model.question?.request == other)
        model.cancel(page)
        #expect(answers == [false, true, false, false])
    }

    @Test func `A navigation or a loss of focus denies the outstanding question once`() throws {
        let request = try setup(.location)
        var answers = [Bool]()
        model.request(request, on: page) { answers.append($0) }
        let stale = try #require(model.prompt(for: page))
        page.location = .empty
        model.answer(stale, on: page, allow: true)
        #expect(answers == [false])
        #expect(!model.hasChoices(for: site))
        let another = SitePanelModel()
        _ = try setup()
        another.attach(page)
        another.request(request, on: page) { answers.append($0) }
        page.canAnswer = { false }
        another.answer(try #require(another.question), on: page, allow: true)
        #expect(answers == [false, false])
        #expect(!another.hasChoices(for: site))
    }

    @Test(arguments: ["other.example", "example.com:8443"])
    func `The same caller has independent choices on different top pages`(host: String) throws {
        let first = try setup(frame: "calls.example")
        let second = PageNavigation()
        let url = try #require(URL(string: "https://" + host))
        second.location = .web(try #require(WebAddress(url)), secure: true)
        second.canAnswer = { true }
        let other = try #require(
            DeviceRequest(
                location: second.location, origin: host,
                frame: first.requester, embedded: true, resource: first.resource))
        var now = ContinuousClock.now
        let session = SitePanelModel { now }
        session.attach(page)
        session.attach(second)
        var answers = [Bool]()
        session.request(first, on: page) { answers.append($0) }
        session.answer(try #require(session.question), on: page, allow: true)
        now += .seconds(6)
        session.request(other, on: second) { answers.append($0) }
        try #require(session.prompt(for: second)?.request == other)
        #expect(session.prompt(for: page) == nil)
        session.answer(try #require(session.question), on: page, allow: true)
        #expect(answers == [true])
        session.answer(try #require(session.question), on: second, allow: false)
        #expect(answers == [true, false])
        #expect(session.decision(for: first) == true)
        #expect(session.decision(for: other) == false)
        session.reset(site)
        #expect(session.decision(for: first) == nil)
        #expect(session.decision(for: other) == false)
        now += .seconds(6)
        session.request(other, on: second) { answers.append($0) }
        #expect(answers == [true, false, false])
        session.request(first, on: page) { answers.append($0) }
        #expect(session.prompt(for: page)?.request == first)
        session.detach(page)
        #expect(answers == [true, false, false, false])
    }

    @Test func `Loss of trust revokes streams and rejects a late start`() throws {
        let request = try setup(.both)
        let url = try #require(URL(string: "https://example.com"))
        var stops = 0
        var answers = [Bool]()
        page.stopCapture = { stops += 1 }
        model.request(request, on: page) { allow in
            answers.append(allow)
            if allow { page.authorize(request) }
        }
        model.answer(try #require(model.question), on: page, allow: true)
        page.checkCapture(video: true, audio: true)
        #expect(stops == 0)
        page.location = .web(try #require(WebAddress(url)), secure: false)
        #expect(stops == 1)
        model.request(request, on: page) { answers.append($0) }
        #expect(answers == [true, false])
        page.checkCapture(video: true, audio: false)
        #expect(stops == 2)
        page.checkCapture(video: false, audio: true)
        #expect(stops == 3)
    }

    @Test func `A second window cannot answer or cancel a pending question`() throws {
        let request = try setup()
        let second = PageNavigation()
        second.location = page.location
        second.canAnswer = { true }
        model.attach(second)
        var answers = [Bool]()
        model.request(request, on: page) { answers.append($0) }
        model.request(request, on: second) { answers.append($0) }
        model.answer(try #require(model.question), on: second, allow: true)
        model.detach(second)
        #expect(answers == [false])
        #expect(model.prompt(for: page)?.request == request)
        model.reset(site)
        #expect(answers == [false, false])
        #expect(model.question == nil)
        #expect(model.decision(for: request) == nil)
    }
}
