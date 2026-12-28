import CoreLocation
import Testing
import WebKit

@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Checks who receives the Mac's position in both engines, always with a made-up place.
@MainActor @Suite(.serialized) struct SiteLocationTests {
    private let site = "birds.example"

    /// A page, its permission questions and everything its document would receive.
    private final class Setup {
        let page = PageNavigation()
        let model: SitePanelModel
        let source = FixturePosition()
        var answers: [SiteLocation.Answer] = []
        var canAnswer = true
        private(set) lazy var place = SiteLocation(status: page, source: source) { [weak self] _, _, answer in
            self?.answers.append(answer)
        }
        private let policy = ScriptPolicy.preview(available: true, failure: nil)

        init(_ site: String, date: @escaping () -> Date = { .now }) throws {
            model = SitePanelModel(date: date)
            #if !PLUME_STORE
                page.engine = .chromium
            #endif
            page.scripts = policy
            page.runningScripts = true
            page.location = .web(try #require(AddressInput.destination(site)), secure: true)
            page.canAnswer = { [weak self] in self?.canAnswer == true }
            page.onPresenter = { [weak self] in self?.place.ask() }
            page.stopLocation = { [weak self] in self?.place.refuse() }
        }

        func allow(_ duration: SitePanelModel.DurationChoice = .once) async throws {
            try await until { model.question != nil }
            model.allowLocation(try #require(model.question), on: page, for: duration)
            try await until { !source.requests.isEmpty }
        }

        func until(_ done: () -> Bool) async throws {
            for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(5)) }
            try #require(done())
        }

        /// Gives anything that shouldn't happen a chance to happen.
        func settle() async throws { try await Task.sleep(for: .milliseconds(60)) }
    }

    @Test func `A page gets readings only after the person allows it and only until it stops asking`() async throws {
        let setup = try Setup(site)
        setup.model.attach(setup.page)
        setup.place.start(document: "one", site: site, precise: false)
        try await setup.until { setup.model.question != nil }
        #expect(setup.model.question?.request.resource == .location)
        #expect(setup.source.requests.isEmpty)
        #expect(setup.answers.isEmpty)

        try await setup.allow()
        let island = try #require(FixturePosition.island)
        setup.source.send(.position(island))
        setup.source.send(.unavailable)
        try await setup.until { setup.answers.count == 3 }
        #expect(setup.answers == [.allowed, .update(.position(island)), .update(.unavailable)])
        #expect(setup.page.locationSite == site)

        // A more exact request replaces the first one, without another question.
        setup.place.start(document: "one", site: site, precise: true)
        try await setup.until { setup.source.requests == [false, true] && setup.source.listeners == 1 }
        #expect(setup.model.question == nil)

        setup.place.stop(document: "another")
        #expect(setup.place.isActive)
        setup.place.stop(document: "one")
        try await setup.until { setup.source.listeners == 0 }
        #expect(!setup.place.isActive)
        #expect(setup.answers.count == 3)
    }

    @Test func `A refusal reaches the page without starting the hardware`() async throws {
        let setup = try Setup(site)
        setup.model.attach(setup.page)
        setup.place.start(document: "one", site: site, precise: true)
        try await setup.until { setup.model.question != nil }
        setup.model.answer(try #require(setup.model.question), on: setup.page, allow: false)
        try await setup.until { !setup.answers.isEmpty }
        // Asking again gets the same answer, without another question.
        setup.place.start(document: "one", site: site, precise: true)
        try await setup.until { setup.answers.count == 2 }
        #expect(setup.answers == [.update(.denied), .update(.denied)])
        #expect(setup.model.question == nil)
        #expect(setup.source.requests.isEmpty)
        #expect(!setup.place.isActive)
    }

    @Test func `A page that changes its mind takes its question away`() async throws {
        let setup = try Setup(site)
        setup.model.attach(setup.page)
        setup.place.start(document: "one", site: site, precise: false)
        try await setup.until { setup.model.question != nil }
        setup.place.stop(document: "one")
        #expect(setup.model.question == nil)
        try await setup.settle()
        #expect(setup.answers.isEmpty)
        #expect(setup.page.locationSite == nil)
        #expect(setup.source.requests.isEmpty)
    }

    @Test func `A request waits until the page can show its question`() async throws {
        let setup = try Setup(site)
        setup.canAnswer = false
        setup.place.start(document: "one", site: site, precise: false)
        setup.model.attach(setup.page)
        try await setup.settle()
        #expect(setup.model.question == nil)
        #expect(setup.answers.isEmpty)
        setup.canAnswer = true
        setup.place.ask()
        try await setup.allow()
        #expect(setup.answers == [.allowed])
    }

    @Test func `A request that names another site is never shown`() async throws {
        let setup = try Setup(site)
        setup.model.attach(setup.page)
        setup.place.start(document: "one", site: "other.example", precise: false)
        try await setup.settle()
        #expect(setup.model.question == nil)
        setup.place.leave()
        #expect(setup.answers == [.update(.denied)])
        #expect(setup.source.requests.isEmpty)
    }

    @Test(arguments: [true, false])
    func `The hardware rests while nobody can see the page`(tab: Bool) async throws {
        let setup = try Setup(site)
        setup.model.attach(setup.page)
        setup.place.start(document: "one", site: site, precise: false)
        try await setup.allow()
        if tab { setup.place.show(hidden: true) } else { setup.place.show(covered: true) }
        try await setup.until { setup.source.listeners == 0 }
        #expect(setup.place.isActive)
        if tab { setup.place.show(hidden: false) } else { setup.place.show(covered: false) }
        try await setup.until { setup.source.listeners == 1 }
        #expect(setup.source.requests.count == 2)
        #expect(setup.model.question == nil)
        #expect(setup.answers == [.allowed])
    }

    @Test(arguments: ["reset", "expiry", "site"])
    func `Losing permission stops the hardware and tells the page`(cause: String) async throws {
        var date = Date.now
        let setup = try Setup(site, date: { date })
        setup.model.attach(setup.page)
        setup.place.start(document: "one", site: site, precise: false)
        try await setup.allow(.day)
        switch cause {
        case "reset": setup.model.reset(site)
        case "expiry":
            date.addTimeInterval(86400)
            setup.model.expireLocations()
        default: setup.page.location = .web(try #require(AddressInput.destination("other.example")), secure: true)
        }
        try await setup.until { setup.source.listeners == 0 }
        #expect(setup.answers == [.allowed, .update(.denied)])
        #expect(setup.page.locationSite == nil)
        #expect(!setup.place.isActive)
        #expect(setup.page.failure == nil)
    }

    @Test func `A new document starts without the old one's access`() async throws {
        let setup = try Setup(site)
        setup.model.attach(setup.page)
        setup.place.start(document: "one", site: site, precise: false)
        try await setup.allow()
        setup.page.replacedDocument()
        setup.place.replaced()
        try await setup.until { setup.source.listeners == 0 }
        #expect(setup.answers == [.allowed])
        setup.place.start(document: "two", site: site, precise: false)
        // Plume can hear about the request before it hears that the document opened.
        setup.canAnswer = false
        setup.place.end()
        setup.place.start(document: "two", site: site, precise: false)
        setup.place.replaced()
        #expect(setup.place.isActive)
    }

    @Test func `A reload that asks before Plume hears about it gets a question`() async throws {
        let setup = try Setup(site)
        setup.model.attach(setup.page)
        setup.place.start(document: "one", site: site, precise: false)
        try await setup.allow()
        setup.answers = []
        // Nothing has told Plume that the first document is gone.
        setup.place.start(document: "two", site: site, precise: false)
        try await setup.until { setup.source.listeners == 0 }
        try await setup.settle()
        #expect(setup.answers.contains(.allowed) == false)
        #expect(setup.page.locationSite == nil)
        #expect(setup.source.requests.count == 1)
    }

    /// A page can read the place once and keep showing it until it learns that access ended.
    @Test func `A reset also reaches a page that already stopped asking`() async throws {
        let setup = try Setup(site)
        setup.model.attach(setup.page)
        setup.place.start(document: "one", site: site, precise: false)
        try await setup.allow()
        setup.place.stop(document: "one")
        #expect(setup.page.locationSite == site)
        // Starting to leave isn't leaving yet, so the open page keeps its access.
        setup.place.leave()
        #expect(setup.answers == [.allowed])
        setup.model.reset(site)
        #expect(setup.answers == [.allowed, .update(.denied)])
        #expect(setup.page.locationSite == nil)
    }

    @Test func `A block in macOS ends the request and explains itself`() async throws {
        let setup = try Setup(site)
        setup.model.attach(setup.page)
        setup.place.start(document: "one", site: site, precise: false)
        try await setup.allow()
        setup.source.send(.denied)
        try await setup.until { setup.answers.count == 2 }
        #expect(setup.answers == [.allowed, .update(.denied)])
        #expect(setup.page.systemDenial == .location)
        #expect(!setup.place.isActive)
    }

    @Test func `Only a usable and recent reading reaches a website`() throws {
        func reading(
            _ latitude: Double = 10, accuracy: Double = 20, vertical: Double = -1, course: Double = -1,
            speed: Double = -1, age: TimeInterval = 0
        ) -> SitePosition? {
            SitePosition(
                CLLocation(
                    coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 20), altitude: 5,
                    horizontalAccuracy: accuracy, verticalAccuracy: vertical, course: course, speed: speed,
                    timestamp: .now.addingTimeInterval(-age)))
        }
        let plain = try #require(reading())
        #expect(plain.altitude == nil && plain.altitudeAccuracy == nil && plain.heading == nil && plain.speed == nil)
        let full = try #require(reading(vertical: 2, course: 90, speed: 3))
        #expect(full.altitude == 5 && full.altitudeAccuracy == 2 && full.heading == 90 && full.speed == 3)
        #expect(reading(91) == nil)
        #expect(reading(accuracy: -1) == nil)
        #expect(reading(age: 3600) == nil)
    }

    #if os(macOS)
        /// The whole way through WebKit, where private pages, frames and later documents get nothing.
        @Test(arguments: ["allowed", "refused", "private"])
        func `A real WebKit page receives the made-up place only when allowed`(answer: String) async throws {
            let address = try #require(AddressInput.destination("https://www.example.com/place"))
            let html = """
                <title>Asking</title><iframe srcdoc="Inside"></iframe><script>
                  const once = (where, options) => new Promise((done, fail) =>
                      where.navigator.geolocation.getCurrentPosition(done, fail, options));
                  const changes = [];
                  addEventListener('load', async () => {
                    const status = await navigator.permissions.query({name: 'geolocation'}), before = status.state;
                    status.onchange = () => changes.push(status.state);
                    const inner = await once(document.querySelector('iframe').contentWindow)
                        .then(() => 'open', error => error.code);
                    try {
                      const place = await once(window, {timeout: 60000}), {coords} = place;
                      // Every name an engine knows must have an answer, also WebKit's own floor. One once threw.
                      const unread = [];
                      for (const name in coords) if (coords[name] === undefined) unread.push(name);
                      for (const name of Object.keys(Object.getOwnPropertyDescriptors(GeolocationCoordinates.prototype)))
                        if (!['constructor', 'toJSON'].includes(name) && coords[name] === undefined) unread.push(name);
                      if (unread.length) throw new Error(unread.join());
                      const real = place instanceof GeolocationPosition && coords instanceof GeolocationCoordinates;
                      document.title = ['Place', inner, before, status.state, coords.latitude, coords.longitude,
                          coords.accuracy, coords.altitude, String(coords.heading), real,
                          Math.abs(Date.now() - place.timestamp) < 60000].join(' ');
                      window.follow = name => navigator.geolocation.watchPosition(
                          place => { document.title = `${name} ${place.coords.latitude}`; },
                          error => { document.title = `Ended ${name} ${error.code} ${changes}`; },
                          {enableHighAccuracy: true});
                      follow('Watch');
                    } catch (error) { document.title = `Refused ${inner} ${error.code} ${changes}`; }
                  });
                </script>
                """
            let storage = answer == "private" ? WebKitStorage() : WebKitStorage(preview: UUID())
            let engine = WebKitPage(storage: storage, restoration: PageRestoration(address: address), simulated: html)
            let source = FixturePosition()
            engine.positions = source
            let policy = ScriptPolicy()
            engine.status.scripts = policy
            // WebKit reports a page as hidden unless its window is really on screen.
            let rect = NSRect(x: 0, y: 0, width: 320, height: 240)
            let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = try #require(engine.open { _ in } as? WKWebView)
            window.contentView = view
            window.orderFrontRegardless()
            defer {
                engine.close()
                window.close()
            }
            func wait(for prefix: String) async throws {
                for _ in 0..<250 where view.title?.hasPrefix(prefix) != true {
                    try await Task.sleep(for: .milliseconds(40))
                }
                try #require(view.title?.hasPrefix(prefix) == true, "The page reported \(view.title ?? "nothing")")
            }
            if answer == "private" {
                try await wait(for: "Refused 1 1")
                #expect(source.requests.isEmpty)
                return
            }
            try await wait(for: "Asking")
            for _ in 0..<200 where engine.status.isLoading { try await Task.sleep(for: .milliseconds(20)) }
            #expect(source.requests.isEmpty)
            // The offline page has no certificate, so the test vouches for it.
            let model = SitePanelModel()
            engine.status.location = .web(address, secure: true)
            engine.status.canAnswer = { true }
            model.attach(engine.status)
            for _ in 0..<200 where model.question == nil { try await Task.sleep(for: .milliseconds(20)) }
            let prompt = try #require(model.question)
            let asked = ContinuousClock.now
            #expect(prompt.request.site == "www.example.com" && prompt.request.resource == .location)
            model.answer(prompt, on: engine.status, allow: answer == "allowed")
            guard answer == "allowed" else {
                try await wait(for: "Refused 1 1 denied")
                #expect(source.requests.isEmpty)
                return
            }
            for _ in 0..<100 where source.listeners == 0 { try await Task.sleep(for: .milliseconds(20)) }
            let island = try #require(FixturePosition.island)
            source.send(.position(island))
            try await wait(for: "Place")
            #expect(view.title == "Place 1 prompt granted 1.5 -157.25 25 3 null true true")
            for _ in 0..<100 where source.requests != [false, true] { try await Task.sleep(for: .milliseconds(20)) }
            #expect(source.requests == [false, true])
            source.send(.position(island))
            try await wait(for: "Watch 1.5")
            // Like a bank that needs the location only to sign in: ending access keeps the page and its session.
            model.reset("www.example.com")
            try await wait(for: "Ended Watch 1 granted,denied")
            for _ in 0..<100 where source.listeners != 0 { try await Task.sleep(for: .milliseconds(20)) }
            #expect(source.listeners == 0)
            #expect(engine.status.failure == nil)
            #expect(engine.open { _ in } === view)
            // The open page can't nag: asking again right away is refused without a question.
            if ContinuousClock.now - asked < .seconds(4) {
                _ = try await view.callAsyncJavaScript("follow('Soon')", contentWorld: .page)
                try await wait(for: "Ended Soon 1")
                #expect(model.question == nil)
            }
            // Later the same document can ask again, and only a new answer gives it the position.
            try await Task.sleep(until: asked + .seconds(5.1), clock: .continuous)
            _ = try await view.callAsyncJavaScript("follow('Later')", contentWorld: .page)
            for _ in 0..<200 where model.question == nil { try await Task.sleep(for: .milliseconds(20)) }
            #expect(source.listeners == 0)
            model.answer(try #require(model.question), on: engine.status, allow: true)
            for _ in 0..<100 where source.listeners == 0 { try await Task.sleep(for: .milliseconds(20)) }
            source.send(.position(island))
            try await wait(for: "Later 1.5")
            // Another document never inherits the access or the readings.
            engine.webView(view, didStartProvisionalNavigation: nil)
            engine.webView(view, didCommit: nil)
            for _ in 0..<100 where source.listeners != 0 { try await Task.sleep(for: .milliseconds(20)) }
            #expect(source.listeners == 0)
            #expect(engine.status.locationSite == nil)
            withExtendedLifetime(policy) {}
        }
    #endif

    #if os(macOS)
        /// Closes a WebKit page while it follows the position, the moment a leak would keep the hardware running.
        @Test func `Closing a page that follows the position frees it and stops the hardware`() async throws {
            let address = try #require(AddressInput.destination("https://www.example.com/place"))
            let html = "<title>Asking</title><script>navigator.geolocation.watchPosition(() => {});</script>"
            let source = FixturePosition()
            let model = SitePanelModel()
            let policy = ScriptPolicy()
            weak var freedEngine: WebKitPage?
            weak var freedPage: PageNavigation?
            weak var freedView: WKWebView?
            do {
                let engine = WebKitPage(
                    storage: WebKitStorage(preview: UUID()), restoration: PageRestoration(address: address),
                    simulated: html)
                engine.positions = source
                engine.status.scripts = policy
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 320, height: 240), styleMask: .borderless,
                    backing: .buffered,
                    defer: false)
                window.isReleasedWhenClosed = false
                let view = try #require(engine.open { _ in } as? WKWebView)
                (freedEngine, freedPage, freedView) = (engine, engine.status, view)
                window.contentView = view
                window.orderFrontRegardless()
                defer {
                    engine.close()
                    window.contentView = nil
                    window.close()
                }
                for _ in 0..<250 where view.title != "Asking" || engine.status.isLoading {
                    try await Task.sleep(for: .milliseconds(20))
                }
                engine.status.location = .web(address, secure: true)
                engine.status.canAnswer = { true }
                model.attach(engine.status)
                for _ in 0..<200 where model.question == nil { try await Task.sleep(for: .milliseconds(20)) }
                model.answer(try #require(model.question), on: engine.status, allow: true)
                for _ in 0..<100 where source.listeners == 0 { try await Task.sleep(for: .milliseconds(20)) }
                try #require(source.listeners == 1)
            }
            for _ in 0..<250 where freedEngine != nil || freedPage != nil || freedView != nil || source.listeners != 0 {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(source.listeners == 0)
            #expect(freedEngine == nil)
            #expect(freedPage == nil)
            #expect(freedView == nil)
            withExtendedLifetime(policy) {}
        }
    #endif

    #if !PLUME_STORE
        /// Reloads a Chromium page and requires a new question, answered only if there is an answer.
        private func reloadAndAnswer(
            _ engine: ChromiumPage, model: SitePanelModel, address: WebAddress, answer: Bool?
        ) async throws {
            let document = engine.status.searchIdentity
            engine.perform(.reload)
            for _ in 0..<200 where engine.status.searchIdentity == document {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(engine.status.searchIdentity != document, "A reload must count as a new document")
            for _ in 0..<200 where engine.status.isLoading { try await Task.sleep(for: .milliseconds(20)) }
            #expect(engine.status.locationSite == nil)
            engine.status.location = .web(address, secure: true)
            engine.status.devices = nil
            model.attach(engine.status)
            for _ in 0..<200 where model.question == nil { try await Task.sleep(for: .milliseconds(20)) }
            let prompt = try #require(model.question, "A reload must ask again")
            if let answer { model.answer(prompt, on: engine.status, allow: answer) }
        }

        /// The whole way through Chromium: a page asks while it loads, and its own frame gets nothing.
        ///
        /// Uses a disposable saved Debug profile, because private pages never have a location.
        @Test(arguments: [true, false])
        func `A real page receives the made-up place only when allowed`(allowed: Bool) async throws {
            let space = UUID()
            let storage = WebKitStorage()
            storage.engines.temporary = false
            let address = try #require(AddressInput.destination("https://www.example.com/place"))
            let engine = ChromiumPage(
                storage: storage, space: space, restoration: PageRestoration(address: address, engine: .chromium))
            let source = FixturePosition()
            engine.positions = source
            let policy = ScriptPolicy.preview(available: true, failure: nil)
            engine.status.scripts = policy
            let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
            let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            let host = NSView(frame: rect)
            window.contentView = host
            let view = engine.open { _ in }
            view.frame = rect
            host.addSubview(view)
            view.layoutSubtreeIfNeeded()
            var title: String? { engine.status.decoration.title }
            func wait(for prefix: String) async throws {
                for _ in 0..<300 where title?.hasPrefix(prefix) != true { try await Task.sleep(for: .milliseconds(40)) }
                try #require(title?.hasPrefix(prefix) == true, "The page reported \(title ?? "nothing")")
            }
            do {
                try await wait(for: "Asking")
                // The offline page has no certificate. Vouch for it only after Chromium's last word on that.
                for _ in 0..<200 where engine.status.isLoading { try await Task.sleep(for: .milliseconds(40)) }
                #expect(source.requests.isEmpty)
                let model = SitePanelModel()
                engine.status.location = .web(address, secure: true)
                engine.status.canAnswer = { true }
                model.attach(engine.status)
                for _ in 0..<200 where model.question == nil { try await Task.sleep(for: .milliseconds(40)) }
                let prompt = try #require(model.question)
                #expect(prompt.request.site == "www.example.com" && prompt.request.resource == .location)
                model.answer(prompt, on: engine.status, allow: allowed)
                if allowed {
                    for _ in 0..<100 where source.listeners == 0 { try await Task.sleep(for: .milliseconds(20)) }
                    #expect(source.requests == [false])
                    source.send(.position(try #require(FixturePosition.island)))
                    try await wait(for: "Place")
                    #expect(title == "Place true false 1 prompt granted 1.5 -157.25 25 3 true true")
                    // The watch asks for the best accuracy, without another question.
                    for _ in 0..<100 where source.requests != [false, true] {
                        try await Task.sleep(for: .milliseconds(20))
                    }
                    #expect(source.requests == [false, true])
                    source.send(.position(try #require(FixturePosition.island)))
                    try await wait(for: "Again 1.5")
                    model.reset("www.example.com")
                    try await wait(for: "Ended 1 true granted,denied")
                    for _ in 0..<100 where source.listeners != 0 { try await Task.sleep(for: .milliseconds(20)) }
                    #expect(source.listeners == 0)
                    #expect(engine.status.failure == nil)
                    // Allow it again, then reload. The new document has the same address but no access.
                    try await Task.sleep(for: .seconds(5))
                    try await reloadAndAnswer(engine, model: model, address: address, answer: true)
                    for _ in 0..<100 where source.listeners == 0 { try await Task.sleep(for: .milliseconds(20)) }
                    source.send(.position(try #require(FixturePosition.island)))
                    try await wait(for: "Place")
                    let readings = source.requests.count
                    try await Task.sleep(for: .seconds(5))
                    try await reloadAndAnswer(engine, model: model, address: address, answer: nil)
                    #expect(engine.status.locationSite == nil)
                    #expect(source.listeners == 0)
                    #expect(source.requests.count <= readings + 1)
                    #expect(title == "Asking")
                } else {
                    try await wait(for: "Refused 1 1")
                    #expect(source.requests.isEmpty)
                }
            } catch {
                Issue.record(error)
            }
            engine.close()
            window.contentView = nil
            await ChromiumEngine.shared.finish(within: .seconds(10))
            #expect(await ChromiumEngine.shared.erase(space: space.uuidString))
            withExtendedLifetime(policy) {}
        }
    #endif
}
