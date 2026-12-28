import Testing
@testable import Plume

/// Maps ask for motion and location at the same moment. iPhone and iPad ask one after the other.
@MainActor struct MotionQuestionTests {
    private let model = SitePanelModel()
    private let page = PageNavigation()
    private let site = "maps.example"

    private func request(_ resource: DeviceRequest.Resource) throws -> DeviceRequest {
        try #require(
            DeviceRequest(location: page.location, origin: site, frame: site, embedded: false, resource: resource))
    }

    private func open() throws {
        page.location = .web(try #require(AddressInput.destination(site)), secure: true)
        page.canAnswer = { true }
        model.attach(page)
    }

    @Test(
        arguments: [DeviceRequest.Resource.motion, .location],
        [(true, true), (true, false), (false, true), (false, false)])
    func `Both questions wait for their own answer`(
        first: DeviceRequest.Resource, answers: (first: Bool, second: Bool)
    ) throws {
        try open()
        let second: DeviceRequest.Resource = first == .motion ? .location : .motion
        var given: [DeviceRequest.Resource: Bool] = [:]
        for resource in [first, second] {
            model.request(try request(resource), on: page) { given[resource] = $0 }
        }
        for (resource, answer) in [(first, answers.first), (second, answers.second)] {
            let question = try #require(model.prompt(for: page))
            #expect(question.request.resource == resource && given[resource] == nil)
            if resource == .location, answer {
                model.allowLocation(question, on: page, for: .once)
            } else {
                model.answer(question, on: page, allow: answer)
            }
            #expect(given[resource] == answer)
        }
        #expect(model.question == nil)
        #expect((page.locationSite != nil) == (first == .location ? answers.first : answers.second))
        // Motion is no camera and no microphone.
        #expect(!page.hasCall && !page.camera && !page.microphone)
    }

    @Test func `A third request during both is refused`() throws {
        try open()
        var refused: [DeviceRequest.Resource] = []
        model.request(try request(.motion), on: page) { _ in }
        model.request(try request(.location), on: page) { _ in }
        for resource in [DeviceRequest.Resource.microphone, .camera, .motion] {
            model.request(try request(resource), on: page) { if !$0 { refused.append(resource) } }
        }
        #expect(refused == [.microphone, .camera, .motion])
        #expect(model.prompt(for: page)?.request.resource == .motion)
    }

    /// Camera and location never wait for each other, as before.
    @Test func `Only motion may stand beside another question`() throws {
        try open()
        var allowed: Bool?
        model.request(try request(.camera), on: page) { _ in }
        model.request(try request(.location), on: page) { allowed = $0 }
        #expect(allowed == false)
    }

    @Test(arguments: [true, false]) func `Leaving the page refuses both`(closes: Bool) throws {
        try open()
        var answers: [Bool] = []
        model.request(try request(.motion), on: page) { answers.append($0) }
        model.request(try request(.location), on: page) { answers.append($0) }
        if closes { model.detach(page) } else { page.replacedDocument() }
        #expect(answers == [false, false])
        #expect(model.question == nil && page.locationSite == nil)
    }

    @Test func `Motion is remembered until Plume closes`() throws {
        try open()
        model.request(try request(.motion), on: page) { _ in }
        model.answer(try #require(model.question), on: page, allow: true)
        var again: Bool?
        model.request(try request(.motion), on: page) { again = $0 }
        #expect(again == true && model.question == nil)
        model.reset(site)
        #expect(!model.hasChoices(for: site))
        #expect(!SitePanelModel().hasChoices(for: site))
    }

    /// A private page has no permission model, so nobody is asked.
    @Test(arguments: [DeviceRequest.Resource.motion, .location, .camera, .microphone])
    func `Private browsing refuses without a question`(resource: DeviceRequest.Resource) throws {
        page.location = .web(try #require(AddressInput.destination(site)), secure: true)
        page.canAnswer = { true }
        #expect(page.devices == nil)
        var allowed: Bool?
        model.request(try request(resource), on: page) { allowed = $0 }
        #expect(allowed == false && model.question == nil)
    }
}
