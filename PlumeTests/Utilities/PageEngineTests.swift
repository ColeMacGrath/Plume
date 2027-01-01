import Foundation
import Testing
import WebKit

@testable import Plume

/// Exercises real pages without accessing the network.
@Suite(.serialized)
@MainActor struct PageEngineTests {
    #if os(macOS)
        /// WebKit must receive pointer-based magnify events even with the sidebar covering part of its view.
        @Test func nativeWebKitPinch() throws {
            let site = try #require(AddressInput.destination("birds.example"))
            let engine = WebKitPage(restoration: PageRestoration(address: site), simulated: "<body>Birds</body>")
            defer { engine.close() }
            let web = try #require(engine.open { _ in } as? WKWebView)
            web.frame = CGRect(x: 0, y: 0, width: 900, height: 500)
            let surface = try #require(web as? any ShieldedPage)
            surface.leadingInset = 210
            #expect(web.allowsMagnification)
            #expect(web.magnification == 1)
        }
    #endif

    @Test func webKitMediaAcrossTabs() async throws {
        let site = try #require(AddressInput.destination("birds.example"))
        let engine = WebKitPage(restoration: PageRestoration(address: site), simulated: "<body>Birds</body>")
        engine.status.scripts = ScriptPolicy()
        let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { _ in BrowserModel(engine: engine) }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        try #require(tabs.visitFromStart(site))
        let page = engine.status
        try #require(tabs.current?.navigation === page)
        var loaded: Bool?
        let view = try #require(engine.open { loaded = $0 } as? WKWebView)
        let limit = ContinuousClock.now + .seconds(10)
        while loaded == nil, .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        try #require(loaded == true)
        let (main, _) = try await DocumentFrames.capture(in: view)
        let model = SitePanelModel()
        model.attach(page)
        page.location = .web(site, secure: true)
        page.canAnswer = { true }
        page.fixtureHardwareAccess = { _ in true }
        var decisions: [WKPermissionDecision] = []
        func ask() {
            engine.webView(
                view, requestMediaCapturePermissionFor: main.securityOrigin,
                initiatedByFrame: main, type: .cameraAndMicrophone
            ) { decisions.append($0) }
        }
        ask()
        let prompt = try #require(model.question)
        model.answer(prompt, on: page, allow: true)
        for _ in 0..<100 where decisions.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try #require(decisions == [.grant])
        page.checkCapture(video: false, audio: false)
        #expect(tabs.calls.first === page)
        page.checkCapture(video: true, audio: true)
        tabs.add()
        model.detach(page)
        #expect(tabs.calls.first === page)
        ask()
        #expect(decisions == [.grant, .deny])
        page.checkCapture(video: false, audio: true)
        #expect(tabs.calls.first === page)
        #expect(await engine.prepareForSleep(allowPicture: true) == nil)
        tabs.calls.first?.endCall()
        #expect(tabs.calls.isEmpty)
        #expect(page.failure == .callEnded)
        #expect(loaded == false)
    }

    #if os(macOS)
        /// Uses WebKit's own simulated camera and microphone, so no device or system question is involved.
        @Test func webKitCallsRunTogether() async throws {
            var engines: [WebKitPage] = []
            let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { restoration in
                let engine = WebKitPage(restoration: restoration, simulated: "<body>Birds</body>")
                engine.status.scripts = ScriptPolicy()
                engine.offlinePictureFixture = true
                engines.append(engine)
                return BrowserModel(engine: engine)
            }
            defer { tabs.shutdown() }
            await tabs.restore(UUID())
            // WebKit waits for a visible page before it asks. Showing one at a time leaves the others in the background.
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 320, height: 240), styleMask: [], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.orderFrontRegardless()
            defer { window.close() }
            let permissions = SitePanelModel()
            let site = try #require(AddressInput.destination("picture.example"))
            func call() async throws -> WKWebView {
                if tabs.selected?.address != nil { tabs.add() }
                try #require(tabs.visitFromStart(site))
                let engine = try #require(engines.last)
                let page = engine.status
                var loaded: Bool?
                let view = try #require(engine.open { loaded = $0 } as? WKWebView)
                try await settles { loaded == true }
                // plume-allow: WebKit's simulated devices replace the real camera and microphone in this test
                view.configuration.preferences.setValue(true, forKey: "mockCaptureDevicesEnabled")
                window.contentView = view
                permissions.attach(page)
                page.location = .web(site, secure: true)
                page.canAnswer = { true }
                page.fixtureHardwareAccess = { _ in true }
                let started = Task { @MainActor in
                    try await view.callAsyncJavaScript(
                        "window.s = await navigator.mediaDevices.getUserMedia({audio: true, video: true}); return true",
                        contentWorld: .page) as? Bool
                }
                // The site's saved answer covers its later calls.
                try await settles { permissions.question != nil || page.hasCall }
                if let question = permissions.question { permissions.answer(question, on: page, allow: true) }
                #expect(try await started.value == true)
                permissions.detach(page)
                return view
            }
            func settles(_ line: SourceLocation = #_sourceLocation, _ done: () -> Bool) async throws {
                let limit = ContinuousClock.now + .seconds(10)
                while !done(), .now < limit { try await Task.sleep(for: .milliseconds(10)) }
                try #require(done(), sourceLocation: line)
            }
            func live(_ view: WKWebView) -> Bool {
                view.microphoneCaptureState == .active && view.cameraCaptureState == .active
            }
            let first = try await call()
            try await settles { live(first) }
            let second = try await call()
            try await settles { live(first) && live(second) }
            #expect(tabs.calls.count == 2)

            // A microphone that was muted before the next call must stay muted.
            await first.setMicrophoneCaptureState(.muted)
            try await settles { first.microphoneCaptureState == .muted && tabs.calls.first?.microphonePaused == true }
            let third = try await call()
            try await settles { first.cameraCaptureState == .active && live(second) && live(third) }
            #expect(first.microphoneCaptureState == .muted)
            tabs.calls.first?.resumeCapture?(.microphone)
            try await settles { live(first) && live(second) && live(third) }

            // Another approval is under way when the person mutes one. The system never undoes that.
            let last = try #require(engines.last)
            let (main, _) = try await DocumentFrames.capture(in: third)
            permissions.attach(last.status)
            var decision: WKPermissionDecision?
            last.webView(
                third, requestMediaCapturePermissionFor: main.securityOrigin, initiatedByFrame: main,
                type: .cameraAndMicrophone
            ) { decision = $0 }
            try await settles { decision == .grant }
            await second.setMicrophoneCaptureState(.muted)
            try await Task.sleep(for: .milliseconds(500))
            #expect(second.microphoneCaptureState == .muted && second.cameraCaptureState == .active)
            #expect(live(first) && live(third))
            permissions.detach(last.status)
            tabs.calls[1].resumeCapture?(.microphone)
            try await settles { live(second) }

            // The page's own mute button works on the track, so bringing the call back never undoes it.
            _ = try await first.callAsyncJavaScript(
                "window.s.getAudioTracks()[0].enabled = false", contentWorld: .page)
            let fourth = try await call()
            try await settles { live(first) && live(second) && live(third) && live(fourth) }
            let silent = try await first.callAsyncJavaScript(
                "return !window.s.getAudioTracks()[0].enabled", contentWorld: .page)
            #expect(silent as? Bool == true)
            for page in tabs.calls.dropFirst(3) { page.endCall() }

            tabs.calls[1].endCall()
            #expect(tabs.calls.count == 2 && live(first) && live(third))
            for page in tabs.calls { page.endCall() }
            #expect(tabs.calls.isEmpty)
        }
    #endif

    @Test func webKitCompletedTracksReleaseTheSidebar() throws {
        let page = PageNavigation()
        let site = try #require(AddressInput.destination("calls.example"))
        page.location = .web(site, secure: true)
        page.reserveCall = { true }
        let devices = try #require(
            DeviceRequest(
                location: page.location, origin: site.authority, frame: site.authority,
                embedded: false, resource: .both))
        let screen = try #require(
            DeviceRequest(
                location: page.location, origin: site.authority, frame: site.authority,
                embedded: false, resource: .screen))
        #expect(!page.beginCall(screen))
        try #require(page.beginCall(devices))
        page.checkCapture(video: true, audio: false)
        page.checkCapture(video: false, audio: false)
        #expect(!page.hasCall)
        var stops = 0
        page.stopCapture = { stops += 1 }
        page.checkCapture(video: false, audio: true)
        #expect(stops == 1)
    }

    /// Changes from the microphone to the camera, which starts only after the microphone stopped.
    @Test func webKitDeviceChangeKeepsTheCall() async throws {
        let page = PageNavigation()
        let site = try #require(AddressInput.destination("calls.example"))
        page.location = .web(site, secure: true)
        page.reserveCall = { true }
        var stops = 0
        page.stopCapture = { stops += 1 }
        func request(_ resource: DeviceRequest.Resource) throws -> DeviceRequest {
            try #require(
                DeviceRequest(
                    location: page.location, origin: site.authority, frame: site.authority,
                    embedded: false, resource: resource))
        }
        try #require(page.beginCall(try request(.microphone)))
        page.checkCapture(video: false, audio: true)
        try #require(page.beginCall(try request(.camera)))
        page.checkCapture(video: false, audio: false)
        #expect(page.hasCall && page.cameraAccess)
        page.checkCapture(video: true, audio: false)
        #expect(stops == 0)
        page.checkCapture(video: false, audio: false)
        #expect(!page.hasCall && !page.cameraAccess && !page.microphoneAccess)

        // An approved device that never starts doesn't keep the call forever.
        try #require(page.beginCall(try request(.microphone)))
        page.checkCapture(video: false, audio: true)
        try #require(page.beginCall(try request(.camera)))
        page.checkCapture(video: false, audio: false)
        for _ in 0..<150 where page.hasCall { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!page.hasCall && !page.cameraAccess)
        page.checkCapture(video: true, audio: false)
        #expect(stops == 1)
    }

    /// Only a search without other edits may leave, and it must still prevent capture.
    @Test func searchEdits() async throws {
        let list = WKUserContentController()
        let observer = PageEdits()
        observer.install(in: list)
        let source = try #require(list.userScripts.first?.source)
        let view = WKWebView()
        let result = try await view.callAsyncJavaScript(
            """
            function check(fields, shouldWarn = true, child = false) {
                const listeners = {};
                let notified = false;
                const window = {
                    addEventListener: (type, callback) => listeners[type] = callback,
                    removeEventListener: type => delete listeners[type],
                    webkit: {messageHandlers: new Proxy({}, {get: () => ({postMessage: () => notified = true})})}
                };
                window.top = child ? {} : window;
                const globalThis = {};
                \(source)
                for (const target of fields) listeners.input?.({isTrusted: true, target});
                if (child) return notified;
                const edited = globalThis[Symbol.for('Plume.edited')];
                return edited(false, false, true) === shouldWarn && edited(false, false, false);
            }
            const search = document.createElement('input');
            search.type = 'search';
            search.autocomplete = 'off';
            const text = document.createElement('input');
            text.name = 'q';
            const draft = document.createElement('textarea');
            if (!check([text]) || !check([search], true, true) ||
                !check([draft, search]) || !check([search, draft])) return false;
            const password = document.createElement('input');
            password.type = 'password';
            if (!check([search, password]) || !check([password, search])) return false;
            if (!check([search], false)) return false;
            search.autocomplete = 'username';
            if (!check([search])) return false;
            text.setAttribute('role', 'searchbox');
            if (!check([text], false)) return false;
            text.removeAttribute('role');
            text.setAttribute('enterkeyhint', 'search');
            if (!check([text], false)) return false;
            text.removeAttribute('enterkeyhint');
            const form = document.createElement('form');
            form.setAttribute('role', 'search');
            form.append(text, draft, password);
            return check([text], false) && check([draft]) && check([password]);
            """, contentWorld: .defaultClient)
        #expect(result as? Bool == true)
    }

    @Test func `Credential advances are trusted, single use and never erase a draft`() async throws {
        let list = WKUserContentController()
        let observer = PageEdits()
        observer.install(in: list)
        let source = try #require(list.userScripts.first?.source)
        let view = WKWebView()
        let result = try await view.callAsyncJavaScript(
            """
            const listeners = {};
            const window = {
                addEventListener: (type, callback) => listeners[type] = callback,
                removeEventListener: type => delete listeners[type],
            };
            window.top = window;
            const globalThis = {};
            const document = {visibilityState: 'visible', hasFocus: () => true};
            let now = 0;
            const performance = {now: () => now};
            \(source)
            const edited = globalThis[Symbol.for('Plume.edited')];
            const form = self.document.createElement('form');
            const input = self.document.createElement('input');
            input.type = 'email';
            const button = self.document.createElement('button');
            form.append(input, button);
            const click = trusted => listeners.click({target: button, button: 0, isTrusted: trusted});
            if (edited(true)) return false;
            listeners.input({target: input, isTrusted: true});
            click(false);
            if (!edited(true)) return false;
            click(true);
            if (!edited(false)) return false;
            click(true);
            if (!edited(true, false)) return false;
            click(true);
            if (edited(true, true) || !edited(true, true)) return false;
            click(true);
            now += 3100;
            if (!edited(true)) return false;
            input.type = 'password';
            listeners.input({target: input, isTrusted: true});
            click(true);
            if (edited(true)) return false;
            listeners.input({target: self.document.createElement('textarea'), isTrusted: true});
            click(true);
            return edited(true) && edited(false);
            """, contentWorld: .defaultClient)
        #expect(result as? Bool == true)
    }

    @Test func `Credential submissions require one form, a trusted action and a fresh gesture`() async throws {
        let list = WKUserContentController()
        let observer = PageEdits()
        observer.install(in: list)
        let source = try #require(list.userScripts.first?.source)
        let view = WKWebView()
        let result = try await view.callAsyncJavaScript(
            """
            const attempt = (hint, trusted, wait, draft, separate, key) => {
                const listeners = {};
                const window = {addEventListener: (type, f) => listeners[type] = f, removeEventListener: () => {}};
                window.top = window;
                const document = {visibilityState: 'visible', hasFocus: () => true};
                const globalThis = {};
                let now = 0;
                const performance = {now: () => now};
                \(source)
                const edited = globalThis[Symbol.for('Plume.edited')];
                const form = self.document.createElement('form');
                const otherForm = self.document.createElement('form');
                const input = self.document.createElement('input');
                input.autocomplete = hint;
                form.append(input);
                const button = self.document.createElement('button');
                (separate ? otherForm : form).append(button);
                listeners.input({target: input, isTrusted: true});
                if (draft) listeners.input({target: self.document.createElement('textarea'), isTrusted: true});
                if (key) {
                    listeners.keydown({target: input, key: 'Enter', isTrusted: trusted});
                    if (key !== 'only') listeners.submit({target: button.form, isTrusted: trusted});
                } else listeners.click({target: button, button: 0, isTrusted: trusted});
                now += wait;
                return [edited(true), edited(true)];
            };
            return [attempt('one-time-code',true,10,false,false,false),
                attempt('username',true,10,false,false,true),
                attempt('one-time-code',false,10,false,false,false),
                attempt('one-time-code',true,3001,false,false,false),
                attempt('one-time-code',true,10,true,false,false),
                attempt('one-time-code',true,10,false,true,false),
                attempt('username',true,10,false,false,'only'),
                attempt('username',true,10,false,true,true),
                attempt('off',true,10,false,false,false)];
            """, contentWorld: .defaultClient)
        let results = try #require(result as? [[Bool]])
        #expect(results == [[false, true], [false, true]] + Array(repeating: [true, true], count: 7))
    }

    @Test func verificationAdvance() async throws {
        let list = WKUserContentController()
        let observer = PageEdits()
        observer.install(in: list)
        let source = try #require(list.userScripts.first?.source)
        let view = WKWebView()
        let result = try await view.callAsyncJavaScript(
            """
            const attempt = (origin, pathname, buttonID, trusted, wait, draft) => {
                const listeners = {};
                const location = {origin, pathname};
                const window = {addEventListener: (type, f) => listeners[type] = f, removeEventListener: () => {}};
                window.top = window;
                const document = {visibilityState: 'visible', hasFocus: () => true};
                const globalThis = {};
                let now = 0;
                const performance = {now: () => now};
                \(source)
                const edited = globalThis[Symbol.for('Plume.edited')];
                const input = self.document.createElement('input');
                input.id = 'totpPin';
                const next = self.document.createElement('div');
                next.id = buttonID;
                const button = self.document.createElement('button');
                next.append(button);
                listeners.input({target: input, isTrusted: true});
                if (draft) listeners.input({target: self.document.createElement('textarea'), isTrusted: true});
                listeners.click({target: button, button: 0, isTrusted: trusted});
                now += wait;
                return [edited(true), edited(true)];
            };
            const host = 'https://accounts.google.com';
            const path = '/v3/signin/challenge/totp';
            return [attempt(host,path,'totpNext',true,10,false),
                attempt(host + '.example',path,'totpNext',true,10,false),
                attempt(host,'/signin/other','totpNext',true,10,false),
                attempt(host,path,'totpNext',false,10,false),
                attempt(host,path,'totpNext',true,3001,false),
                attempt(host,path,'totpNext',true,10,true),
                attempt(host,path,'other',true,10,false)];
            """, contentWorld: .defaultClient)
        let results = try #require(result as? [[Bool]])
        #expect(results == [[false, true]] + Array(repeating: [true, true], count: 6))
    }

    @Test func `Scripted sign-in requires an explicit HTTPS route`() throws {
        for path in ["/v3/signin/challenge", "/login", "/Sign-In/start"] {
            let url = try #require(URL(string: "https://garden.example" + path))
            #expect(PageEdits.signInRoute(url))
        }
        for text in [
            "http://garden.example/login", "https://login.example/", "https://garden.example/?next=/login",
            "https://garden.example/payment", "https://garden.example/not-signin",
        ] {
            let url = try #require(URL(string: text))
            #expect(!PageEdits.signInRoute(url))
        }
    }

    #if os(macOS)
        @Test func `Incoming app authorization retains tracking protection and cannot create a tab picture`()
            async throws
        {
            let initial = try #require(
                URL(
                    string:
                        "https://id.example/entry?response_type=code&redirect_uri=sample-app%3A%2F%2Fauth%2Fcallback&state=sample_state_12345"
                ))
            let address = try #require(WebAddress(initial))
            let store = WebKitStorage()
            store.protection.useOrdinaryDefault(TrackingDefault())
            #expect(!store.protection.rules(address.authority).extraTracking)
            let engine = WebKitPage(
                storage: store, restoration: PageRestoration(address: address), simulated: "<title>Sign in</title>")
            defer { engine.close() }
            let callback = try #require(ExternalAppCallback(address))
            engine.status.externalCallback = callback
            var ready = false
            let view = try #require(engine.open { ready = $0 } as? WKWebView)
            let deadline = ContinuousClock.now + .seconds(8)
            while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(15)) }
            try #require(ready && view.url == initial)
            #expect(engine.status.activeProtection.extraTracking)
            engine.status.location = .web(address, secure: true)
            engine.status.allowsTabPicture = true
            #expect(engine.status.pictureIdentity == nil)
            engine.status.externalCallback = nil
            #expect(engine.status.pictureIdentity != nil)
        }
    #endif

    @Test func `Instant Back rejects old default generations but accepts freshly loaded history`() async throws {
        let initial = try #require(AddressInput.destination("first.example/"))
        let second = try #require(AddressInput.destination("second.example/"))
        let third = try #require(AddressInput.destination("third.example/"))
        let store = WebKitStorage()
        let preference = TrackingDefault()
        store.protection.useOrdinaryDefault(preference)
        let html = "<title>Offline history</title><p>Local example</p>"
        let engine = WebKitPage(storage: store, restoration: PageRestoration(address: initial), simulated: html)
        defer { engine.close() }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        func finish(_ address: WebAddress) async throws {
            let deadline = ContinuousClock.now + .seconds(10)
            while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            try #require(ready && view.url == address.url)
        }
        try await finish(initial)
        let oldItem = try #require(view.backForwardList.currentItem)
        preference.enabled = true
        ready = false
        view.loadSimulatedRequest(URLRequest(url: second.url), responseHTML: html)
        try await finish(second)
        let newItem = try #require(view.backForwardList.currentItem)
        try #require(oldItem !== newItem)
        ready = false
        view.loadSimulatedRequest(URLRequest(url: third.url), responseHTML: html)
        try await finish(third)
        #expect(await engine.webView(view, shouldGoTo: newItem, willUseInstantBack: true))
        #expect(await !engine.webView(view, shouldGoTo: oldItem, willUseInstantBack: true))
        preference.enabled = false
        #expect(await !engine.webView(view, shouldGoTo: newItem, willUseInstantBack: true))
        #expect(await engine.webView(view, shouldGoTo: oldItem, willUseInstantBack: false))
    }

    @Test func `Icon lookup omits paths and rejects sensitive routes`() throws {
        let ordinary = try #require(AddressInput.destination("https://garden.example:8443/path?q=rose#bloom"))
        #expect(WebKitPage.iconOrigin(for: ordinary) == "https://garden.example:8443")
        for route in ["log%69n", "checkout", "account?token=sample", "start#sign-in"] {
            let sensitive = try #require(AddressInput.destination("https://garden.example/\(route)"))
            #expect(WebKitPage.iconOrigin(for: sensitive) == nil)
        }
    }

    @Test func `Icon reads are bounded to a single credential free same origin request`() async throws {
        let address = try #require(AddressInput.destination("garden.example"))
        let page = WebKitPage(restoration: PageRestoration(address: address), simulated: "<title>Garden</title>")
        defer { page.close() }
        var ready = false
        let view = try #require(page.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready, .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        let checks = try await view.callAsyncJavaScript(
            """
            const expected = 'https://garden.example';
            const location = new URL(expected + '/?updated');
            const isSecureContext = true;
            const fields = window.document.createElement('form');
            const document = { baseURI: expected, head: { children: [] }, querySelector: s => fields.querySelector(s) };
            const link = href => ({ localName: 'link', relList: { contains: () => true }, getAttribute: () => href });
            document.head.children = [
                link('https://garden.example:444/a.png'), link('https://other.example/a.ico'),
                link('/a.png?tracking=1'), link('/icon.png'), link('/extra.ico')
            ];
            let requests = 0;
            let optionsOK = true;
            let control = 'max-age=60';
            let vary = 'Accept-Encoding';
            let size = 1;
            let redirect = false;
            const fetch = async (url, options) => {
                ++requests;
                optionsOK &&= url === expected + '/icon.png' && options.credentials === 'omit' &&
                    options.mode === 'same-origin' && options.referrerPolicy === 'no-referrer' &&
                    options.redirect === 'error' && options.cache === 'no-store';
                const headers = new Headers({'Content-Type':'image/png','Cache-Control':control,'Age':'5','Vary':vary});
                return {status: 200, redirected: redirect, url, headers, body: new Response(new Uint8Array(size)).body};
            };
            let end = 0;
            const performance = { getEntriesByType: () => [{ domContentLoadedEventEnd: end }] };
            async function read(remote, cached) {
                \(SiteIcon.script)
            }
            // The rest of a page that was cut off could hold a password field.
            if (await read(true, '') || await read(true, '/icon.png') || requests) return false;
            end = 1;
            if (await read(false, '') || requests) return false;
            const field = window.document.createElement('input');
            fields.append(field);
            for (const hint of ['username', 'section-order billing cc-number', 'one-time-code', 'current-password']) {
                field.autocomplete = hint;
                if (await read(true, '') || await read(true, '/icon.png') || requests) return false;
            }
            field.removeAttribute('autocomplete');
            field.type = 'password';
            if (await read(true, '') || requests) return false;
            field.remove();
            if (!(await read(true, '/icon.png'))?.hit || requests) return false;
            if ((await read(true, ''))?.seconds !== 55 || requests !== 1) return false;
            control = 'no-store, max-age=600';
            if ((await read(true, ''))?.seconds !== 0 || requests !== 2) return false;
            redirect = true;
            if (await read(true, '') || requests !== 3) return false;
            redirect = false;
            size = 49153;
            if (await read(true, '') || requests !== 4) return false;
            size = 1;
            control = 'max-age=60';
            vary = 'Cookie';
            if ((await read(true, ''))?.seconds !== 0 || requests !== 5) return false;
            const touch = href => ({...link(href), relList: {contains: name => name === 'apple-touch-icon'}});
            document.head.children = [touch('https://other.example/icon.png'), touch('/icon.png')];
            if (!(await read(true, '')) || requests !== 6) return false;
            const sized = (href, size) => ({...link(href), getAttribute: key => key === 'sizes' ? size : href});
            document.head.children = [sized('/tiny.png', '16x16'), sized('https://other.example/b.png', '112x112'),
                sized('/huge.png', '999x999'), sized('/icon.png', '128x128')];
            if (!(await read(true, '/icon.png'))?.hit || requests !== 6) return false;
            location.hostname = 'other.example';
            return !(await read(true, '')) && requests === 6 && optionsOK;
            """, contentWorld: .defaultClient)
        #expect(checks as? Bool == true)
    }

    /// WebKit ends the return to a page that was left while loading with a cancellation instead of a finish.
    @Test func `Going back to a page that was left while loading restores its icon`() async throws {
        let address = try #require(AddressInput.destination("garden.example"))
        let icon =
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNQSDjwHwAEJAJA6qdhxgAAAABJRU5ErkJggg=="
        let engine = WebKitPage(
            restoration: PageRestoration(address: address),
            simulated: """
                <head><title>Garden</title>
                <link rel="icon" href="data:image/png;base64,\(icon)"></head>
                """)
        defer { engine.close() }
        let decoration = engine.status.decoration
        let view = try #require(engine.open { _ in } as? WKWebView)
        try await settle { decoration.icon != nil }
        engine.webView(view, didStartProvisionalNavigation: nil)
        engine.webView(view, didCommit: nil)
        #expect(decoration.icon == nil)
        engine.webView(view, didFail: nil, withError: URLError(.cancelled))
        try await settle { decoration.icon != nil }
        #expect(decoration.title == "Garden")
        #expect(engine.status.failure == nil)
    }

    @Test(arguments: [false, true])
    func `History skips restoration and includes explicit new tabs and subsequent pages`(child: Bool) async throws {
        let initial = try #require(AddressInput.destination("example.com/start"))
        let engine = WebKitPage(restoration: PageRestoration(address: initial), simulated: "<title>First</title>")
        defer { engine.close() }
        engine.status.recordInitialVisit = child
        var visits: [WebAddress] = []
        engine.status.onVisit = { address, _ in visits.append(address) }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        #expect(visits == (child ? [initial] : []))
        ready = false
        let next = try #require(AddressInput.destination("example.com/next"))
        view.loadSimulatedRequest(URLRequest(url: next.url), responseHTML: "<title>Next</title>")
        let nextDeadline = ContinuousClock.now + .seconds(10)
        while !ready && .now < nextDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        #expect(visits == (child ? [initial, next] : [next]))
        engine.webViewWebContentProcessDidTerminate(view)
        engine.close()
        engine.webView(view, didFinish: nil)
        #expect(visits == (child ? [initial, next] : [next]))
    }

    @Test func `A saved document loads once and releases its view on close`() async throws {
        let engine = WebKitPage()
        engine.status.onVisit = { _, _ in Issue.record("The offline article cannot be a visit") }
        weak var released: WKWebView?
        do {
            var result: Bool?
            let view = try #require(engine.open { result = $0 } as? WKWebView)
            released = view
            #expect(engine.open { _ in Issue.record("Repeated open replaced the callback") } === view)
            let deadline = ContinuousClock.now + .seconds(10)
            while (result == nil || view.title != "Flight feathers") && .now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(result == true)
            #expect(view.title == "Flight feathers")
            let agent = try await view.evaluateJavaScript("navigator.userAgent", in: nil, contentWorld: .defaultClient)
            let value = try #require(agent as? String)
            #expect(value.contains("Version/") && value.contains("Safari/") && !value.contains("Plume"))
            try #require(view.loadHTMLString("<title>Replacement</title>", baseURL: nil) != nil)
            let end = ContinuousClock.now + .seconds(5)
            while view.isLoading && .now < end {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(!view.isLoading)
            #expect(view.title == "Flight feathers")
            #expect(result == true)
            engine.close()
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while released != nil && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(released == nil)
    }

    /// Closing during presentation must cancel the scheduled load, even if the engine reopens.
    @Test func closeBeforeInitialLoad() async throws {
        var started: [WKWebView] = []
        let engine = WebKitPage(start: { view, _ in
            started.append(view)
            return nil
        })
        defer { engine.close() }
        _ = engine.open { _ in Issue.record("Closed page reported a load") }
        engine.close()
        var results: [Bool] = []
        let current = try #require(engine.open { results.append($0) } as? WKWebView)
        #expect(started.isEmpty)
        let deadline = ContinuousClock.now + .seconds(3)
        while results.isEmpty && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(started.count == 1 && started.first === current)
        #expect(results == [false])
    }

    @Test func `A refused load reports failure and closes its gate`() async throws {
        let engine = WebKitPage(start: { _, _ in nil })
        defer { engine.close() }
        var results: [Bool] = []
        let view = try #require(engine.open { results.append($0) } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(3)
        while results.isEmpty && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(results == [false])
        try #require(view.loadHTMLString("<title>Unexpected</title>", baseURL: nil) != nil)
        let rejectionDeadline = ContinuousClock.now + .seconds(3)
        while view.isLoading && .now < rejectionDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!view.isLoading)
        #expect(view.title != "Unexpected")
        #expect(results == [false])
    }

    @Test func `A lost process fails only its own page and stale callbacks are ignored`() throws {
        let engine = WebKitPage()
        defer { engine.close() }
        var results: [Bool] = []
        let first = try #require(engine.open { results.append($0) } as? WKWebView)
        engine.webViewWebContentProcessDidTerminate(first)
        engine.webView(first, didFinish: nil)
        #expect(results == [false])
        engine.close()
        let second = try #require(engine.open { results.append($0) } as? WKWebView)
        engine.webView(first, didFinish: nil)
        engine.webViewWebContentProcessDidTerminate(first)
        engine.webView(first, didFail: nil, withError: URLError(.cancelled))
        #expect(results == [false])
        engine.webViewWebContentProcessDidTerminate(second)
        #expect(results == [false, false])
    }

    @Test func `Opening a document isolates its data and blocks active content`() throws {
        let engine = WebKitPage()
        defer { engine.close() }
        let view = try #require(engine.open { _ in } as? WKWebView)
        let settings = view.configuration
        #expect(!settings.websiteDataStore.isPersistent)
        #expect(settings.preferences.isFraudulentWebsiteWarningEnabled)
        #expect(settings.upgradeKnownHostsToHTTPS)
        #expect(settings.showsSystemScreenTimeBlockingView)
        #expect(!settings.preferences.javaScriptCanOpenWindowsAutomatically)
        #expect(!settings.defaultWebpagePreferences.allowsContentJavaScript)
        #expect(!settings.allowsAirPlayForMediaPlayback)
        #expect(settings.mediaTypesRequiringUserActionForPlayback == .all)
        let scripts = settings.userContentController.userScripts
        #if os(macOS)
            try #require(scripts.count == 2)
        #else
            // iPhone and iPad fill in Apple’s own passwords, so no script looks for sign-in fields.
            try #require(scripts.count == 1)
        #endif
        let observer = try #require(scripts.first)
        #expect(observer.injectionTime == .atDocumentStart)
        #expect(!observer.isForMainFrameOnly)
        #expect(observer.source.contains("Plume.edited"))
        #expect(observer.source.contains("Plume.takeClick"))
        #expect(observer.source.contains("!event.isTrusted"))
        #expect(!observer.source.contains("target.value"))
        #if os(macOS)
            // Sign-in fields only matter in the main frame. A page without a profile has no passkeys.
            let fields = try #require(scripts.last)
            #expect(fields.injectionTime == .atDocumentStart)
            #expect(fields.isForMainFrameOnly)
            #expect(fields.source.contains("Plume.login"))
        #endif
        #expect(!scripts.contains { $0.source.contains("PublicKeyCredential") })
        #expect(settings.webExtensionController == nil)
        #expect(!view.isInspectable)
        engine.close()
        let next = try #require(engine.open { _ in } as? WKWebView)
        #expect(next.configuration.websiteDataStore !== settings.websiteDataStore)
    }
}
