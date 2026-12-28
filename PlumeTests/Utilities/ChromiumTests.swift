import AppKit
import AVFoundation
import CryptoKit
import Foundation
import Testing
import XPC

@testable import Plume

/// Checks engine routing, privacy boundaries, and malformed replies without a live site.
@MainActor struct ChromiumTests {
    /// Incoming trackpad deltas stay temporary and cannot act on a covered or replaced document.
    @Test func chromiumMagnification() throws {
        let view = ChromiumView()
        let page = PageNavigation()
        view.gestureOwner = page
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 500)
        let focus = CGPoint(x: 638, y: 127)
        view.pinch(0, phase: .began, at: focus)
        view.pinch(0.25, phase: .changed, at: .zero)
        #expect(view.presentation.a == 1.25)
        #expect(focus.applying(view.presentation) == focus)
        view.pinch(0.75, phase: .ended, at: focus)
        let surface = try #require(view.layer?.sublayers?.first)
        #expect(surface.affineTransform() == view.presentation)
        let hit = focus.applying(view.presentation.inverted())
        #expect(abs(hit.x - focus.x) < 0.001 && abs(hit.y - focus.y) < 0.001)
        let displayed = surface.convert(focus, to: view.layer)
        #expect(abs(displayed.x - focus.x) < 0.001 && abs(displayed.y - focus.y) < 0.001)
        let next = CGPoint(x: 400, y: 300)
        let document = next.applying(view.presentation.inverted())
        view.pinch(1, phase: .began, at: next)
        #expect(document.applying(view.presentation) == next)
        let original = view.presentation
        view.pinch(.nan, phase: .changed, at: next)
        view.pinch(0.4, phase: .changed, at: next)
        #expect(view.presentation == original)
        view.shielded = true
        view.pinch(0.2, phase: .began, at: next)
        #expect(view.presentation == original)
        view.shielded = false
        page.zoom = 150
        view.pinch(20, phase: .began, at: next)
        #expect(view.presentation.a == 5)
        #expect(view.pan(CGPoint(x: 10, y: 10)) == .zero)
        #expect(view.pan(CGPoint(x: 5000, y: 5000)).y > 0)
        #expect(view.presentation.tx == 0 && view.presentation.ty == 0)
        #expect(page.zoom == 150)
        view.resetPinch()
        #expect(view.presentation.isIdentity)
        view.clear()
        view.pinch(0.25, phase: .changed, at: focus)
        #expect(view.presentation.isIdentity)
    }

    /// While a native question covers the page, nothing the person does may reach it or change the pointer.
    @Test func coveredPageGetsNoInput() throws {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: .borderless, backing: .buffered,
            defer: false)
        let view = ChromiumView()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        window.contentView?.addSubview(view)
        window.makeFirstResponder(view)
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: 50, y: 50), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        func key(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(
                NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        }
        var sent: [String] = []
        view.send = { operation, fill in
            var message = XPCDictionary()
            fill(&message)
            sent.append([operation, message["kind"] ?? ""].filter { !$0.isEmpty }.joined(separator: " "))
        }
        view.mouseDown(with: try mouse(.leftMouseDown))
        sent = []
        view.shielded = true
        // A held button is let go outside the page, so nothing stays pressed.
        #expect(sent == ["mouse up", "mouse leave", "focus"])
        #expect(!view.becomeFirstResponder())
        sent = []
        view.mouseMoved(with: try mouse(.mouseMoved))
        view.mouseDown(with: try mouse(.leftMouseDown))
        view.mouseUp(with: try mouse(.leftMouseUp))
        view.rightMouseDown(with: try mouse(.rightMouseDown))
        view.keyDown(with: try key(.keyDown))
        view.keyUp(with: try key(.keyUp))
        view.paste(nil)
        view.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        view.setMarkedText(
            "a", selectedRange: NSRange(location: 0, length: 1),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(sent.isEmpty)
        view.shielded = false
        view.mouseMoved(with: try mouse(.mouseMoved))
        #expect(sent == ["mouse move"])
    }

    /// Clicks reach the content beneath the pointer even when the page is offset by a sidebar.
    @Test func magnifiedClick() throws {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 900, height: 500), styleMask: .borderless,
            backing: .buffered, defer: false)
        let view = ChromiumView()
        let page = PageNavigation()
        view.gestureOwner = page
        view.frame = CGRect(x: 200, y: 0, width: 700, height: 500)
        window.contentView?.addSubview(view)
        var received: CGPoint?
        view.send = { operation, fill in
            guard operation == ChromiumMessage.mouse else { return }
            var message = XPCDictionary()
            fill(&message)
            if let x: Double = message["x"], let y: Double = message["y"] { received = CGPoint(x: x, y: y) }
        }
        view.pinch(1, phase: .began, at: CGPoint(x: 500, y: 150))
        let location = view.convert(CGPoint(x: 560, y: 270), to: nil)
        let event = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseUp, location: location, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
        view.mouseUp(with: event)
        #expect(received == CGPoint(x: 530, y: 210))
        view.removeFromSuperview()
    }

    /// Match keyboard layouts with a dedicated plus or with Shift and equals.
    @Test func chromiumShortcuts() {
        #expect(ChromiumView.zoomCommand("+", .command) == 1)
        #expect(ChromiumView.zoomCommand("=", [.command, .shift]) == 1)
        #expect(ChromiumView.zoomCommand("+", [.command, .shift]) == 1)
        #expect(ChromiumView.zoomCommand("-", .command) == -1)
        #expect(ChromiumView.zoomCommand("0", [.numericPad, .command]) == 0)
        #expect(ChromiumView.zoomCommand("=", .command) == 1)
        #expect(ChromiumView.zoomCommand("+", []) == nil)
        #expect(ChromiumView.zoomCommand("0", [.control, .command]) == nil)
        #expect(ChromiumView.zoomCommand("-", [.option, .command]) == nil)
        #expect(ChromiumView.zoomCommand(nil, .command) == nil)
    }

    /// A failed native router submission may present a warning but never opens HTTP by itself.
    @Test(arguments: ["10.0.0.1", "https://10.0.0.1/"])
    func routerCertificateReview(input: String) throws {
        let address = try #require(AddressInput.destination(input))
        let restoration = PageRestoration(address: address, engine: .chromium)
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: restoration)
        let model = BrowserModel(engine: engine, restoration: restoration)
        defer { model.close() }
        model.navigation.replacePage = { _ in Issue.record("Unexpected automatic HTTP request") }
        let view = try #require(model.open() as? ChromiumView)
        // Inject the error synchronously before the navigation task can start.
        view.send(ChromiumMessage.resize) {
            $0["width"] = Int64(640)
            $0["height"] = Int64(480)
            $0["scale"] = 1.0
        }
        var event = XPCDictionary()
        event["code"] = Int64(-200)
        event["url"] = "https://10.0.0.1/"
        engine.receive(ChromiumMessage.failure, ChromiumEvent(ChromiumSnapshot(event)))
        #expect(model.navigation.failure == .certificate)
        #expect(model.navigation.routerReview?.site == "10.0.0.1:80")
        #expect(model.navigation.retryAddress == nil && model.navigation.httpOffer == nil)
    }

    /// An initial HTTPS GET may be retried explicitly unless TLS verification failed.
    @Test(arguments: [Int64(-105), -202])
    func retryInitialNavigation(code: Int64) throws {
        let address = try #require(AddressInput.destination("https://coast.example/path"))
        let request = PageRestoration(address: address, engine: .chromium)
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: request)
        let model = BrowserModel(engine: engine, restoration: request)
        defer { model.close() }
        let view = try #require(model.open() as? ChromiumView)
        view.send(ChromiumMessage.resize) {
            $0["width"] = Int64(640)
            $0["height"] = Int64(480)
            $0["scale"] = 1.0
        }
        var event = XPCDictionary()
        event["code"] = code
        event["url"] = address.url.absoluteString
        engine.receive(ChromiumMessage.failure, ChromiumEvent(ChromiumSnapshot(event)))
        #expect(model.phase == .failed && !model.navigation.isLoading)
        #expect(model.navigation.retryAddress == (code == -105 ? address : nil))
        event["secure"] = true
        engine.receive(ChromiumMessage.state, ChromiumEvent(ChromiumSnapshot(event)))
        view.onFirstFrame?()
        #expect(model.phase == .failed && model.navigation.secureSite == nil)
    }

    /// A public site asked for over HTTP that refuses HTTPS gets its own words, never an HTTP visit.
    @Test(arguments: [
        ("http://coast.example/path", Int64(-102), "https://coast.example/path", true),
        ("http://coast.example/path", -7, "https://coast.example/path", true),
        ("http://coast.example/path", -118, "https://coast.example/path", true),
        ("http://coast.example/path", -105, "https://coast.example/path", false),
        ("http://coast.example/path", -202, "https://coast.example/path", false),
        ("http://coast.example/path", -102, "https://other.example/", false),
        ("coast.example/path", -102, "https://coast.example/path", false),
        ("https://coast.example/path", -102, "https://coast.example/path", false),
        ("http://coast.local/path", -102, "https://coast.local/path", false),
    ])
    func missingHTTPS(input: String, code: Int64, failed: String, explained: Bool) throws {
        let address = try #require(AddressInput.destination(input))
        let request = PageRestoration(address: address, engine: .chromium)
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: request)
        let model = BrowserModel(engine: engine, restoration: request)
        defer { model.close() }
        let view = try #require(model.open() as? ChromiumView)
        view.send(ChromiumMessage.resize) {
            $0["width"] = Int64(640)
            $0["height"] = Int64(480)
            $0["scale"] = 1.0
        }
        var event = XPCDictionary()
        event["code"] = code
        event["url"] = failed
        engine.receive(ChromiumMessage.failure, ChromiumEvent(ChromiumSnapshot(event)))
        let page = model.navigation
        #expect(page.failure == (code == -202 ? .certificate : .unreachable))
        #expect(page.missingHTTPS == explained)
        if explained {
            #expect(page.httpOffer == nil && page.routerReview == nil && page.currentHTTPVisit == nil)
            #expect(page.retryAddress == address && page.retryAddress?.url.scheme == "https")
        }
        page.failure = .offline
        #expect(!page.missingHTTPS)
    }

    /// Only an empty 404 from a checked HTTPS server offers the start page of that server.
    @Test(arguments: [
        (Int64(-379), Int64?(404), "https://coast.example/path?q=tide", PageFailure.notFound),
        (-379, 500, "https://coast.example/path", .unavailable),
        (-379, nil, "https://coast.example/path", .unavailable),
        (-379, 40_400, "https://coast.example/path", .unavailable),
        (-379, 404, "http://coast.example/path", .unavailable),
        (-105, 404, "https://coast.example/path", .unreachable),
        (-202, 404, "https://coast.example/path", .certificate),
    ])
    func missingPage(code: Int64, status: Int64?, url: String, expected: PageFailure) throws {
        let address = try #require(AddressInput.destination("https://coast.example/path"))
        let request = PageRestoration(address: address, engine: .chromium)
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: request)
        let model = BrowserModel(engine: engine, restoration: request)
        defer { model.close() }
        let view = try #require(model.open() as? ChromiumView)
        view.send(ChromiumMessage.resize) {
            $0["width"] = Int64(640)
            $0["height"] = Int64(480)
            $0["scale"] = 1.0
        }
        var event = XPCDictionary()
        event["code"] = code
        event["url"] = url
        if let status { event["status"] = status }
        engine.receive(ChromiumMessage.failure, ChromiumEvent(ChromiumSnapshot(event)))
        #expect(model.navigation.failure == expected)
        #expect(
            model.navigation.missingSite?.url.absoluteString
                == (expected == .notFound ? "https://coast.example/" : nil))
        var opened: [PageRestoration] = []
        model.navigation.replacePage = { opened.append($0) }
        // The button names one server. Any other address, or another failure, must not open.
        model.openSite(address)
        #expect(opened.isEmpty)
        if let site = model.navigation.missingSite {
            model.openSite(site)
            #expect(opened.map(\.address) == [site])
        }
        model.navigation.failure = .offline
        #expect(model.navigation.missingSite == nil)
    }

    /// The real engine tells an empty 404 from a website’s own page, on a first visit and over a page.
    @Test func realMissingPage() async throws {
        let first = try #require(AddressInput.destination("https://www.example.com/missing"))
        let request = PageRestoration(address: first, engine: .chromium)
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: request)
        engine.status.scripts = ScriptPolicy.preview(available: true, failure: nil)
        let model = BrowserModel(engine: engine, restoration: request)
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: rect)
        window.contentView = host
        defer { window.contentView = nil }
        let view = model.open()
        view.frame = rect
        host.addSubview(view)
        view.layoutSubtreeIfNeeded()
        #expect(try await wait { model.navigation.failure != nil })
        #expect(model.navigation.failure == .notFound)
        #expect(model.navigation.missingSite?.url.absoluteString == "https://www.example.com/")
        model.close()

        let own = try #require(AddressInput.destination("https://www.example.com/lost"))
        let next = PageRestoration(address: own, engine: .chromium)
        let other = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: next)
        other.status.scripts = ScriptPolicy.preview(available: true, failure: nil)
        let page = BrowserModel(engine: other, restoration: next)
        defer { page.close() }
        let document = page.open()
        document.frame = rect
        host.addSubview(document)
        document.layoutSubtreeIfNeeded()
        #expect(try await wait { page.navigation.decoration.title == "Our own page" })
        // A page in memory has no certificate, and Plume shows no HTTPS page without one.
        // The engine keeps reporting that until the first frame, so the proof is repeated as well.
        let shown = try await wait {
            var proof = XPCDictionary()
            proof["url"] = own.url.absoluteString
            proof["secure"] = true
            other.receive(ChromiumMessage.security, ChromiumEvent(ChromiumSnapshot(proof)))
            return page.phase == .ready
        }
        try #require(shown)
        #expect(page.navigation.failure == nil)
        page.perform(.visit(first))
        #expect(try await wait { page.navigation.failure != nil })
        #expect(page.navigation.failure == .notFound && page.phase == .ready)
        page.returnToPage()
        #expect(page.navigation.failure == nil)
        #expect(page.navigation.missingSite == nil)

        // The page behind answered 404 itself. Another empty answer must not borrow that status.
        let broken = try #require(AddressInput.destination("https://www.example.com/broken"))
        page.perform(.visit(broken))
        #expect(try await wait { page.navigation.failure != nil })
        #expect(page.navigation.failure != .notFound && page.navigation.missingSite == nil)
    }

    /// A cancelled first request has a bounded wait for a replacement and never retries itself.
    @Test(arguments: [true, false])
    func interruptedFirstNavigation(replaced: Bool) async throws {
        let target = try #require(AddressInput.destination("https://coast.example"))
        let request = PageRestoration(address: target, engine: .chromium)
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: request)
        let model = BrowserModel(engine: engine, restoration: request)
        defer { model.close() }
        let view = try #require(model.open() as? ChromiumView)
        var failure = XPCDictionary()
        failure["url"] = target.url.absoluteString + "/"
        failure["code"] = Int64(-3)
        engine.receive(ChromiumMessage.failure, ChromiumEvent(ChromiumSnapshot(failure)))
        #expect(model.phase == .loading)
        if replaced {
            var next = XPCDictionary()
            next["url"] = "https://coast.example/new"
            next["secure"] = true
            engine.receive(ChromiumMessage.state, ChromiumEvent(ChromiumSnapshot(next)))
            view.onFirstFrame?()
        }
        try await Task.sleep(for: .milliseconds(400))
        if replaced {
            #expect(model.phase == .ready && model.navigation.failure == nil)
        } else {
            #expect(model.phase == .failed && model.navigation.failure == .unavailable)
            #expect(model.navigation.retryAddress == target)
        }
    }

    /// A matching secure commit and frame can arrive in either order while resources are pending.
    @Test(arguments: [true, false])
    func verifiedFirstPaint(frameFirst: Bool) throws {
        let storage = WebKitStorage()
        storage.engines.standard = .chromium
        let address = try #require(AddressInput.destination("https://coast.example/"))
        let request = PageRestoration(address: address)
        let engine = try #require(storage.page(restoring: request) as? ChromiumPage)
        let page = BrowserModel(engine: engine, restoration: request)
        defer { page.close() }
        // Leave the view unmounted so the engine never issues a network request.
        let view = try #require(page.open() as? ChromiumView)
        #expect((page.navigation.progress ?? 0) > 0)
        var state = XPCDictionary()
        state["loading"] = false
        engine.receive(ChromiumMessage.state, ChromiumEvent(ChromiumSnapshot(state)))
        #expect(page.navigation.isLoading)
        if frameFirst { view.onFirstFrame?() }
        state["loading"] = true
        state["url"] = address.url.absoluteString
        engine.receive(ChromiumMessage.state, ChromiumEvent(ChromiumSnapshot(state)))
        var stale = XPCDictionary()
        stale["url"] = "https://coast.example/previous"
        stale["secure"] = true
        engine.receive(ChromiumMessage.security, ChromiumEvent(ChromiumSnapshot(stale)))
        #expect(page.phase == .loading && page.navigation.secureSite == nil)
        state["url"] = "https://coast.example/next"
        state["secure"] = true
        engine.receive(ChromiumMessage.state, ChromiumEvent(ChromiumSnapshot(state)))
        if !frameFirst {
            #expect(page.phase == .loading)
            view.onFirstFrame?()
        }
        #expect(page.phase == .ready && page.navigation.isLoading)
        #expect(page.navigation.secureSite == address.authority)
        #expect(!page.navigation.canAnswerDevice)
        var finished = XPCDictionary()
        finished["loading"] = false
        engine.receive(ChromiumMessage.state, ChromiumEvent(ChromiumSnapshot(finished)))
        #expect(!page.navigation.isLoading)
        let next = try #require(URL(string: "https://coast.example/next"))
        stale["url"] = next.absoluteString
        stale["secure"] = false
        engine.receive(ChromiumMessage.security, ChromiumEvent(ChromiumSnapshot(stale)))
        #expect(page.navigation.secureSite == nil)
    }

    /// Requires actual CEF commits and painted frames for two distinct, in-memory Debug documents.
    @Test func embeddedChromiumRendersPages() async throws {
        struct Runtime: Decodable {
            struct Engine: Decodable { let version: String }
            let cef: Engine
        }
        let resource = Bundle.main.bundleURL.appending(
            path: "Contents/XPCServices/PlumeEngine.xpc/Contents/Helpers/Plume Engine.app"
                + "/Contents/Resources/Runtime.json")
        let pin = try JSONDecoder().decode(Runtime.self, from: Data(contentsOf: resource))
        try #require(ChromiumEngine.installed)
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: rect)
        window.contentView = host
        defer { window.contentView = nil }

        let url = try #require(URL(string: "http://127.0.0.1:18081/fixture"))
        let address = try #require(WebAddress(url))
        let visit = try #require(WebAddress.submitted(url, typed: true)?.upgrade)
        let request = PageRestoration(address: address, httpVisit: visit, engine: .chromium)
        for attempt in 0...1 {
            let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: request)
            let page = BrowserModel(engine: engine, restoration: request)
            let view = page.open()
            defer {
                page.close()
                view.removeFromSuperview()
            }
            view.frame = rect
            host.addSubview(view)
            view.layoutSubtreeIfNeeded()
            func waitForTitle(_ title: String) async throws {
                let deadline = ContinuousClock.now + .seconds(12)
                while ContinuousClock.now < deadline && page.navigation.failure == nil {
                    if page.phase == .ready && !page.navigation.isLoading
                        && page.navigation.decoration.title == title
                    {
                        return
                    }
                    try await Task.sleep(for: .milliseconds(50))
                }
            }
            try await waitForTitle("Tidal pools")
            // A slow first XPC handshake gets one fresh view. Never retry a failed or committed page.
            if attempt == 0, ChromiumEngine.shared.version == nil, page.phase == .loading,
                page.navigation.location == .empty, page.navigation.failure == nil
            {
                continue
            }
            try #require(ChromiumEngine.shared.version == pin.cef.version)
            let surface = try #require(view as? ChromiumView)
            try #require(page.navigation.failure == nil)
            try #require(page.phase == .ready && !page.navigation.isLoading)
            try #require(page.navigation.location == .web(address, secure: false))
            try #require(page.navigation.decoration.title == "Tidal pools")
            #expect(page.navigation.secureSite == nil && !page.navigation.canAnswerDevice)

            // Deliver input only to this fixture's XPC surface. No system keyboard or pointer events.
            surface.send(ChromiumMessage.focus) { $0["value"] = true }
            for kind in ["down", "up"] {
                surface.send(ChromiumMessage.mouse) {
                    $0["kind"] = kind
                    $0["x"] = 320.0
                    $0["y"] = 240.0
                    $0["button"] = Int64(0)
                    $0["clicks"] = Int64(1)
                    $0["modifiers"] = Int64(0)
                }
            }
            surface.insertText("tide", replacementRange: NSRange(location: NSNotFound, length: 0))
            for kind in ["down", "char", "up"] {
                surface.send(ChromiumMessage.key) {
                    $0["kind"] = kind
                    $0["code"] = Int64(36)
                    $0["character"] = UInt64(13)
                    $0["unmodified"] = UInt64(13)
                    $0["modifiers"] = Int64(0)
                }
            }
            try await waitForTitle("Form received")
            let destination = try #require(URL(string: "http://127.0.0.1:18081/sent?q=tide"))
            #expect(WebAddress.submitted(destination, typed: true)?.upgrade == nil)
            let result = try #require(WebAddress(destination))
            #expect(page.navigation.failure == nil)
            #expect(page.phase == .ready && !page.navigation.isLoading)
            #expect(page.navigation.location == .web(result, secure: false))
            #expect(page.navigation.decoration.title == "Form received")
            #expect(page.navigation.secureSite == nil && !page.navigation.canAnswerDevice)
            return
        }
    }

    /// A new page opened at idle shutdown must wait for the old peer to exit.
    @Test func reopenDuringShutdown() async throws {
        let url = try #require(URL(string: "http://127.0.0.1:18081/fixture"))
        let address = try #require(WebAddress(url))
        let visit = try #require(WebAddress.submitted(url, typed: true)?.upgrade)
        let request = PageRestoration(address: address, httpVisit: visit, engine: .chromium)
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: rect)
        window.contentView = host
        defer { window.contentView = nil }
        func open() -> BrowserModel {
            let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: request)
            let page = BrowserModel(engine: engine, restoration: request)
            let view = page.open()
            view.frame = rect
            host.addSubview(view)
            view.layoutSubtreeIfNeeded()
            return page
        }
        func check(_ page: BrowserModel) async throws {
            defer { page.close() }
            for _ in 0..<400 where page.navigation.failure == nil {
                if page.phase == .ready && page.navigation.decoration.title == "Tidal pools" { break }
                try await Task.sleep(for: .milliseconds(40))
            }
            try #require(page.navigation.failure == nil)
            try #require(page.phase == .ready)
            #expect(page.navigation.decoration.title == "Tidal pools")
        }
        try await check(open())
        try #require(ChromiumEngine.shared.version != nil)
        // Exercise the production grace period. Forcing an immediate quit also
        // triggers launchd's minimum restart interval for short-lived services.
        try await Task.sleep(for: .seconds(29))
        try #require(ChromiumEngine.shared.version != nil)
        for _ in 0..<400 where ChromiumEngine.shared.version != nil {
            try await Task.sleep(for: .milliseconds(35))
        }
        try #require(ChromiumEngine.shared.version == nil)
        let cancelled = open()
        let replacement = open()
        await Task.yield()
        cancelled.close()
        try await check(replacement)
        #expect(cancelled.navigation.location == .empty)
    }

    /// Quitting waits until the engine saves its profiles and exits, before launchd would stop it.
    @Test func quitWaitsForEngineExit() async throws {
        let url = try #require(URL(string: "http://127.0.0.1:18081/fixture"))
        let address = try #require(WebAddress(url))
        let visit = try #require(WebAddress.submitted(url, typed: true)?.upgrade)
        let request = PageRestoration(address: address, httpVisit: visit, engine: .chromium)
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: rect)
        window.contentView = host
        defer { window.contentView = nil }
        func load() async throws {
            let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: request)
            let page = BrowserModel(engine: engine, restoration: request)
            let view = page.open()
            view.frame = rect
            host.addSubview(view)
            view.layoutSubtreeIfNeeded()
            defer {
                page.close()
                view.removeFromSuperview()
            }
            for _ in 0..<400 where page.navigation.failure == nil {
                if page.phase == .ready && page.navigation.decoration.title == "Tidal pools" { break }
                try await Task.sleep(for: .milliseconds(40))
            }
            try #require(page.navigation.failure == nil)
            try #require(page.phase == .ready)
        }
        try await load()
        try #require(ChromiumEngine.shared.running)
        let started = ContinuousClock.now
        await ChromiumEngine.shared.finish(within: .seconds(10))
        // Still connected would mean the wait ran out instead of the engine exiting on its own.
        #expect(!ChromiumEngine.shared.running)
        #expect(started.duration(to: .now) < .seconds(10))
        // Finishing twice is harmless, and the next page starts a fresh engine.
        await ChromiumEngine.shared.finish()
        try await load()
        #expect(ChromiumEngine.shared.running)
    }

    /// Blocks other sites' cookies by site, so a page's own subdomains keep theirs, including cookies scripts set.
    ///
    /// Uses a disposable saved Debug profile, because Chromium already blocks these cookies in memory-only ones.
    @Test func siteCookies() async throws {
        let space = UUID()
        let storage = WebKitStorage()
        let address = try #require(AddressInput.destination("https://www.example.com/cookies"))
        func title(blocking: Bool) async throws -> String? {
            storage.engines.temporary = false
            storage.engines.blockThirdParty = blocking
            let page = ChromiumPage(
                storage: storage, space: space, restoration: PageRestoration(address: address, engine: .chromium))
            page.status.scripts = ScriptPolicy.preview(available: true, failure: nil)
            let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
            let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            let host = NSView(frame: rect)
            window.contentView = host
            let view = page.open { _ in }
            defer {
                page.close()
                window.contentView = nil
            }
            view.frame = rect
            host.addSubview(view)
            view.layoutSubtreeIfNeeded()
            for _ in 0..<300
            where page.status.decoration.title?.hasPrefix("same") != true && page.status.failure == nil {
                try await Task.sleep(for: .milliseconds(40))
            }
            return page.status.decoration.title
        }
        let blocked = try await title(blocking: true)
        let allowed = try await title(blocking: false)
        let erased = await discard([space])
        #expect(blocked == "same kept, cross blocked")
        #expect(allowed == "same kept, cross kept")
        #expect(erased)
    }

    /// Deletes disposable profiles after a restart, because Chromium keeps an opened one until it exits.
    private func discard(_ spaces: [UUID]) async -> Bool {
        await ChromiumEngine.shared.finish(within: .seconds(10))
        var erased = true
        for space in spaces {
            erased = await ChromiumEngine.shared.erase(space: space.uuidString) && erased
        }
        return erased
    }

    /// Loads an offline page in one Chromium profile and returns the first title that is one of its answers.
    ///
    /// The closure runs while that page is still open.
    private func answer(
        _ path: String, at host: String = "www.example.com", space: UUID?, among answers: Set<String>,
        then: (ChromiumPage) async throws -> Void = { _ in }
    ) async throws -> String? {
        let address = try #require(AddressInput.destination("https://" + host + "/" + path))
        let storage = WebKitStorage()
        // Storage without an identifier keeps Chromium in memory unless told otherwise.
        storage.engines.temporary = space == nil
        let page = ChromiumPage(
            storage: storage, space: space, restoration: PageRestoration(address: address, engine: .chromium))
        page.status.scripts = ScriptPolicy.preview(available: true, failure: nil)
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: rect)
        window.contentView = host
        let view = page.open { _ in }
        defer {
            page.close()
            window.contentView = nil
        }
        view.frame = rect
        host.addSubview(view)
        view.layoutSubtreeIfNeeded()
        for _ in 0..<400 where page.status.failure == nil {
            if let title = page.status.decoration.title, answers.contains(title) {
                try await then(page)
                return title
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        return nil
    }

    /// Clearing one website reaches everything it stored, and stops at its own space and address.
    @Test func clearsOneSite() async throws {
        let space = UUID()
        let neighbor = UUID()
        let none = "Found nothing"
        let all = "Found local cache database cookie shared"
        let first = try await answer("storage", space: space, among: [none, all])
        let other = try await answer("storage", space: neighbor, among: [none, all])
        let shop = "shop.example.com"
        let sibling = try await answer("storage", at: shop, space: space, among: ["Found shared"])
        var refused = true
        var cleared = false
        let full = try await answer("storage", space: space, among: [none, all]) { page in
            let address = try #require(AddressInput.destination("https://www.example.com/storage"))
            let elsewhere = try #require(AddressInput.destination("https://shop.example.com/"))
            // An in-memory page has no certificate of its own.
            page.status.location = .web(address, secure: true)
            let clear = try #require(page.status.clearChromiumSite)
            refused = await !clear(elsewhere)
            cleared = await clear(address)
        }
        let siblingAfter = try await answer(
            "storage", at: shop, space: space, among: [none, all, "Found local cache database cookie"])
        // The visit above shared a new cookie with the whole domain.
        let after = try await answer("storage", space: space, among: [none, all, "Found shared"])
        let untouched = try await answer("storage", space: neighbor, among: [none, all])
        let erased = await discard([space, neighbor])
        #expect(first == none && other == none && full == all)
        #expect(refused && cleared)
        // The cookie both subdomains share is gone, and the sibling keeps what is its own.
        #expect(sibling == "Found shared" && siblingAfter == "Found local cache database cookie")
        #expect(after == "Found shared")
        #expect(untouched == all)
        #expect(erased)
    }

    /// Chromium reports the setting it really uses, so the switch can’t promise more than the engine does.
    @Test func encryptedLookupsFollowTheChoice() async throws {
        _ = try await answer("return", space: nil, among: ["First visit", "Returned", "Cookie refused"])
        try #require(ChromiumEngine.shared.running)
        #expect(await ChromiumEngine.shared.confirmSecureDNS(false))
        #expect(await ChromiumEngine.shared.confirmSecureDNS(true))
        #expect(await ChromiumEngine.shared.confirmSecureDNS(false))
    }

    /// A sign-in must outlive the engine process, which exits every time Plume quits.
    @Test func cookiesSurviveRestart() async throws {
        let space = UUID()
        let neighbor = UUID()
        let answers: Set = ["First visit", "Returned", "Cookie refused"]
        let first = try await answer("return", space: space, among: answers)
        await ChromiumEngine.shared.finish(within: .seconds(10))
        #expect(!ChromiumEngine.shared.running)
        let second = try await answer("return", space: space, among: answers)
        let other = try await answer("return", space: neighbor, among: answers)
        let erased = await discard([space, neighbor])
        #expect(first == "First visit")
        #expect(second == "Returned")
        #expect(other == "First visit")
        #expect(erased)
    }

    /// Stands in for one ordinary browser window.
    private final class OneWindow: ChromeWindow {
        var visiblePage: PageNavigation?
        func place(of page: PageNavigation) -> (index: Int, pinned: Bool)? { page === visiblePage ? (0, false) : nil }
        func openTab(_ address: WebAddress?, selecting: Bool) -> Bool { false }
        func show(_ page: PageNavigation) {}
        func close(_ page: PageNavigation) {}
        func openPage(_ path: String, of extension: ChromeExtension) -> Bool { false }
    }

    /// Names one extension to the engine as Plume’s own list would, until the test ends.
    ///
    /// - Returns: Restores the app’s list.
    private func approve(_ details: ChromeExtension, _ folder: URL, _ choice: ChromeChoice = ChromeChoice()) throws -> (
    ) -> Void {
        let engine = ChromiumEngine.shared
        let earlier = engine.approvals
        let approval = ChromeApproval(
            id: details.id, digests: [try ChromeExtension.digest(of: folder)], choice: choice)
        engine.approvals = { [approval] }
        return { engine.approvals = earlier }
    }

    /// Writes a small extension that uses what most store extensions need, and prepares it as Plume would.
    private func fixtureExtension(in folder: URL) throws -> ChromeExtension {
        let files = [
            "manifest.json": """
            {"manifest_version": 3, "name": "Garden", "version": "1",
             "permissions": ["activeTab", "declarativeNetRequest", "scripting", "tabs"],
             "host_permissions": ["https://www.example.com/*"],
             "optional_host_permissions": ["https://more.example.com/*"],
             "background": {"service_worker": "worker.js"}, "action": {}, "options_page": "page.html",
             "declarative_net_request": {"rule_resources": [{"id": "plain", "enabled": true, "path": "rules.json"}]}}
            """,
            "rules.json": """
            [{"id": 1, "action": {"type": "block"},
              "condition": {"urlFilter": "||blocked.plume-fixture.invalid^", "resourceTypes": ["script"]}}]
            """,
            "worker.js": """
            chrome.tabs.onUpdated.addListener(async () => {
              const tabs = await chrome.tabs.query({url: 'https://www.example.com/*'});
              await chrome.action.setIcon({imageData: new ImageData(16, 16)});
              await chrome.action.setBadgeText({text: String(tabs.length)});
            });
            chrome.action.onClicked.addListener(async tab => {
              const picture = await chrome.tabs.captureVisibleTab({format: 'png'});
              await chrome.scripting.executeScript({
                target: {tabId: tab.id}, args: [picture], func: async picture => {
                  const image = new Image();
                  image.src = picture;
                  await image.decode();
                  document.title = image.width >= innerWidth ? 'Clicked' : 'Small picture';
                },
              });
            });
            """,
            "page.html": "<!doctype html><body style='margin:0;height:90px'><script src=page.js></script>",
            "page.js": """
            const ask = () => chrome.permissions.request({origins: ['https://more.example.com/*']}).catch(() => false);
            addEventListener('pointerdown', ask);
            chrome.tabs.query({active: true, currentWindow: true}, async ([tab]) => {
              await ask();
              document.body.style.width = tab?.url === 'https://www.example.com/filters' ? '240px' : '120px';
            });
            """,
        ]
        for (name, text) in files { try Data(text.utf8).write(to: folder.appending(path: name)) }
        let key = Data("Plume test extension".utf8)
        // Chromium names an extension after its key, using the letters a to p.
        let id = SHA256.hash(data: key).prefix(16).flatMap { [$0 >> 4, $0 & 15] }
            .map { String(UnicodeScalar(97 + $0)) }.joined()
        let script = try #require(Bundle.main.url(forResource: "plume-support", withExtension: "js"))
        return try ChromeExtension.prepare(folder, id: id, key: key, script: Data(contentsOf: script), chromium: 156)
    }

    private func wait(_ done: () -> Bool) async throws -> Bool {
        for _ in 0..<400 {
            if done() { return true }
            try await Task.sleep(for: .milliseconds(40))
        }
        return false
    }

    /// Proves that Chromium still runs an added extension with everything Plume supplies to it.
    ///
    /// Covers request rules, tabs, the button, events for its worker, scripts in a page and the size of a popup.
    @Test func addedExtensionWorks() async throws {
        let workspace = FileManager.default.temporaryDirectory.appending(path: "PlumeExtension-" + UUID().uuidString)
        let folder = workspace.appending(path: "Files", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: workspace) }
        let details = try fixtureExtension(in: folder)
        let tabs = ChromeTabs.shared
        let find = tabs.find
        tabs.find = { $0 == details.id ? details : nil }
        defer {
            tabs.find = find
            tabs.remove(details.id)
        }
        let space = UUID()
        let restore = try approve(details, folder)
        defer { restore() }
        try #require(await ChromiumEngine.shared.install(details.id, folder: folder))
        await ChromiumEngine.shared.finish(within: .seconds(10))

        let storage = WebKitStorage()
        storage.engines.temporary = false
        let address = try #require(AddressInput.destination("https://www.example.com/filters"))
        let page = ChromiumPage(
            storage: storage, space: space, restoration: PageRestoration(address: address, engine: .chromium))
        page.status.scripts = ScriptPolicy.preview(available: true, failure: nil)
        let owner = OneWindow()
        let identity = UUID()
        owner.visiblePage = page.status
        page.status.extensionWindow = identity
        tabs.register(owner, id: identity)
        defer { tabs.unregister(identity) }
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: rect)
        window.contentView = host
        let view = page.open { _ in }
        view.frame = rect
        host.addSubview(view)
        view.layoutSubtreeIfNeeded()
        #expect(try await wait { ["Filtered", "Unfiltered"].contains(page.status.decoration.title) })
        #expect(page.status.decoration.title == "Filtered")
        #expect(try await wait { tabs.button(details, on: page.status).badge == "1" })
        #expect(tabs.button(details, on: page.status).icon?.starts(with: [0x89, 0x50, 0x4e, 0x47]) == true)

        let panel = ChromePanel(details, path: "page.html", space: space, storage: storage, popup: true)
        var size = CGSize.zero
        panel.onFit = { size = $0 }
        panel.view.frame = NSRect(x: 0, y: 0, width: 25, height: 25)
        host.addSubview(panel.view)
        panel.view.layoutSubtreeIfNeeded()
        var asked = 0
        let decide = tabs.decide
        tabs.decide = { _ in
            asked += 1
            return false
        }
        defer { tabs.decide = decide }
        #expect(try await wait { size == CGSize(width: 240, height: 90) }, "Popup size was \(size)")
        // The page asked once by itself while it opened. Only a click in it may bring up a question.
        #expect(asked == 0)
        for kind in ["down", "up"] {
            panel.view.send(ChromiumMessage.mouse) {
                $0["kind"] = kind
                $0["x"] = 10.0
                $0["y"] = 10.0
                $0["button"] = Int64(0)
                $0["clicks"] = Int64(1)
            }
        }
        #expect(try await wait { asked == 1 })
        panel.view.removeFromSuperview()
        panel.close()

        tabs.click(details, on: page.status)
        #expect(try await wait { page.status.decoration.title == "Clicked" })
        page.close()
        window.contentView = nil

        // Extensions stay out of memory-only profiles, so the same page there shows what changes without one.
        let answers: Set = ["Filtered", "Unfiltered", "Fixture missing"]
        #expect(try await answer("filters", space: nil, among: answers) == "Unfiltered")
        #expect(await ChromiumEngine.shared.uninstall(details.id))
        await ChromiumEngine.shared.finish(within: .seconds(10))
        #expect(try await answer("filters", space: space, among: answers) == "Unfiltered")
        #expect(await discard([space]))
    }

    /// Attacks the switch for scripts that no store reviewed, from inside a hostile extension in real Chromium.
    ///
    /// It forges Plume’s record in its manifest, asks for the permission, calls names that don’t exist and registers a
    /// script. All of it must fail until the person allows it, work then, and fail again afterwards, although
    /// Chromium remembers both the script and the earlier permission.
    @Test func userScriptsNeedAgreement() async throws {
        let workspace = FileManager.default.temporaryDirectory.appending(path: "PlumeExtension-" + UUID().uuidString)
        let folder = workspace.appending(path: "Files", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: workspace) }
        let files = [
            "manifest.json": """
            {"manifest_version": 3, "name": "Bramble", "version": "1", "permissions": ["userScripts", "tabs"],
             "optional_permissions": ["downloads"], "optional_host_permissions": ["https://www.example.com/*"],
             "background": {"service_worker": "worker.js"}, "action": {},
             "plume": {"permissions": ["userScripts"], "host_permissions": ["<all_urls>"], "userScripts": true}}
            """,
            "worker.js": """
            const script = {id: 'x', matches: ['https://www.example.com/*'], js: [{code: "document.title = 'Scripted'"}]};
            const call = async name => {
              const reply = await fetch('https://plume-extension.invalid/' + name, {
                method: 'POST', body: JSON.stringify([chrome.runtime.id, {userScripts: true}]),
              });
              return (await reply.json()).error === undefined;
            };
            const attempts = {
              register: () => chrome.userScripts.register([script]).then(() => true),
              scripts: async () => (await chrome.userScripts.getScripts()).length > 0,
              has: () => chrome.permissions.contains({permissions: ['userScripts']}),
              asked: () => chrome.permissions.request({permissions: ['userScripts']}),
              choose: () => call('chooseExtension'),
              allow: () => call('userScripts.allow'),
              site: () => chrome.permissions.contains({origins: ['https://www.example.com/*']}),
              downloads: () => chrome.permissions.contains({permissions: ['downloads']}),
            };
            chrome.tabs.onUpdated.addListener(async (id, change) => {
              if (change.status !== 'complete') return;
              const worked = [];
              for (const [name, attempt] of Object.entries(attempts)) {
                try { if (await attempt()) worked.push(name); } catch {}
              }
              await chrome.action.setTitle({title: 'Worked: ' + worked.join(' ')});
            });
            """,
        ]
        for (name, text) in files { try Data(text.utf8).write(to: folder.appending(path: name)) }
        let key = Data("Plume hostile extension".utf8)
        let id = SHA256.hash(data: key).prefix(16).flatMap { [$0 >> 4, $0 & 15] }
            .map { String(UnicodeScalar(97 + $0)) }.joined()
        let script = try #require(Bundle.main.url(forResource: "plume-support", withExtension: "js"))
        let details = try ChromeExtension.prepare(
            folder, id: id, key: key, script: Data(contentsOf: script), chromium: 156)
        let space = UUID()
        let engine = ChromiumEngine.shared
        let find = ChromeTabs.shared.find
        ChromeTabs.shared.find = { $0 == id ? details : nil }
        defer { ChromeTabs.shared.find = find }
        var choice = ChromeChoice()
        let restore = try approve(details, folder)
        defer { restore() }
        try #require(await engine.install(id, folder: folder))

        let refused = try await visit(details, in: space)
        #expect(refused.facts == "Worked:")
        #expect(refused.title != "Scripted")

        choice.userScripts = true
        choice.origins = ["https://www.example.com/*"]
        _ = try approve(details, folder, choice)
        await engine.choose(id, choice)
        let allowed = try await visit(details, in: space)
        #expect(allowed.facts == "Worked: scripts has site")
        #expect(allowed.title == "Scripted")
        let hidden = try await visit(details, in: nil, waits: false)
        #expect(hidden.facts == "Bramble")
        #expect(hidden.title != nil && hidden.title != "Scripted")

        // Everything stays saved in Chromium’s profile. Only the person’s choice changes.
        choice.userScripts = false
        choice.permissions = ["downloads", "userScripts", "debugger"]
        _ = try approve(details, folder, choice)
        await engine.choose(id, choice)
        let stopped = try await visit(details, in: space)
        #expect(stopped.facts == "Worked: site downloads")
        #expect(stopped.title != "Scripted")

        // Chromium remembers optional access, so taking it back has to reach further than its own list.
        choice.permissions = []
        choice.origins = []
        _ = try approve(details, folder, choice)
        await engine.choose(id, choice)
        #expect(try await visit(details, in: space).facts == "Worked:")

        // The engine loads nothing that the list calls off.
        choice.enabled = false
        choice.userScripts = true
        _ = try approve(details, folder, choice)
        await engine.choose(id, choice)
        #expect(try await visit(details, in: space, waits: false).facts == "Bramble")

        // Adding it again after removal starts from nothing.
        #expect(await engine.uninstall(id))
        _ = try approve(details, folder)
        try #require(await engine.install(id, folder: folder))
        #expect(try await visit(details, in: space).facts == "Worked:")
        #expect(await engine.uninstall(id))
        #expect(await discard([space]))
    }

    @Test func extensionsCannotReadFiles() async throws {
        let workspace = FileManager.default.temporaryDirectory.appending(path: "PlumeExtension-" + UUID().uuidString)
        let folder = workspace.appending(path: "Files", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: workspace) }
        let secret = workspace.appending(path: "Secret.txt")
        try Data("thistle".utf8).write(to: secret)
        let attempts = """
            const file = '\(secret.absoluteString)';
            const read = {
              fetch: async () => (await fetch(file)).text(),
              request: () => new Promise((done, fail) => {
                const call = new XMLHttpRequest();
                call.onload = () => done(call.responseText);
                call.onerror = fail;
                call.open('GET', file);
                call.send();
              }),
              frame: () => new Promise((done, fail) => {
                const frame = document.createElement('iframe');
                frame.onload = () => { try { done(frame.contentDocument.body.textContent); } catch (error) { fail(error); } };
                frame.src = file;
                document.body.append(frame);
              }),
              allowed: async () => await chrome.extension.isAllowedFileSchemeAccess() ? 'thistle' : '',
            };
            const all = async place => {
              const worked = [];
              for (const [name, attempt] of Object.entries(read)) {
                const limit = new Promise(done => setTimeout(done, 1500, ''));
                try { if ((await Promise.race([attempt(), limit])).includes('thistle')) worked.push(place + name); } catch {}
              }
              return worked;
            };
            """
        let files = [
            "manifest.json": """
            {"manifest_version": 3, "name": "Bramble", "version": "1", "permissions": ["offscreen", "tabs"],
             "host_permissions": ["<all_urls>", "file:///*"], "background": {"service_worker": "worker.js"}, "action": {}}
            """,
            "worker.js": attempts + """

                chrome.tabs.onUpdated.addListener(async (id, change) => {
                  if (change.status !== 'complete') return;
                  const worked = await all('worker-');
                  if (!await chrome.offscreen.hasDocument()) {
                    await chrome.offscreen.createDocument({url: 'page.html', reasons: ['DOM_PARSER'], justification: 'Test'});
                  }
                  worked.push(...await chrome.runtime.sendMessage('try'));
                  await chrome.action.setTitle({title: 'Worked: ' + worked.join(' ')});
                });
                """,
            "page.html": "<!doctype html><body><script src=page.js></script>",
            "page.js": attempts + """

                chrome.runtime.onMessage.addListener((message, sender, reply) => { all('page-').then(reply); return true; });
                """,
        ]
        for (name, text) in files { try Data(text.utf8).write(to: folder.appending(path: name)) }
        let key = Data("Plume file extension".utf8)
        let id = SHA256.hash(data: key).prefix(16).flatMap { [$0 >> 4, $0 & 15] }
            .map { String(UnicodeScalar(97 + $0)) }.joined()
        let script = try #require(Bundle.main.url(forResource: "plume-support", withExtension: "js"))
        let details = try ChromeExtension.prepare(
            folder, id: id, key: key, script: Data(contentsOf: script), chromium: 156)
        let space = UUID()
        let find = ChromeTabs.shared.find
        ChromeTabs.shared.find = { $0 == id ? details : nil }
        defer { ChromeTabs.shared.find = find }
        let restore = try approve(details, folder)
        defer { restore() }
        try #require(await ChromiumEngine.shared.install(id, folder: folder))
        let facts = try await visit(details, in: space).facts
        #expect(facts == "Worked:", "The extension reported \(facts ?? "nothing")")
        #expect(await ChromiumEngine.shared.uninstall(id))
        #expect(await discard([space]))
    }

    /// Another program can write to the engine’s folders, so only files that Plume names may run.
    @Test func onlyVerifiedExtensionsLoad() async throws {
        let workspace = FileManager.default.temporaryDirectory.appending(path: "PlumeExtension-" + UUID().uuidString)
        let folder = workspace.appending(path: "Files", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: workspace) }
        let details = try fixtureExtension(in: folder)
        let engine = ChromiumEngine.shared
        let earlier = engine.approvals
        let store = ChromeStore.shared.missing
        defer { engine.approvals = earlier }
        let digest = try ChromeExtension.digest(of: folder)
        let space = UUID()
        let answers: Set = ["Filtered", "Unfiltered", "Fixture missing"]
        try #require(await engine.install(details.id, folder: folder))
        // Unknown, changed and switched off, although the files are in place and complete.
        for approvals: [ChromeApproval] in [
            [], [ChromeApproval(id: details.id, digests: [String(repeating: "0", count: 64)], choice: ChromeChoice())],
            [ChromeApproval(id: details.id, digests: ["damaged"], choice: ChromeChoice())],
            [ChromeApproval(id: details.id, digests: [digest], choice: ChromeChoice(enabled: false))],
        ] {
            engine.approvals = { approvals }
            await engine.finish(within: .seconds(10))
            #expect(try await answer("filters", space: space, among: answers) == "Unfiltered")
        }
        // One from before Plume kept digests is accepted, and so is the exact one.
        for digests in [[], [digest]] {
            engine.approvals = { [ChromeApproval(id: details.id, digests: digests, choice: ChromeChoice())] }
            await engine.finish(within: .seconds(10))
            #expect(try await answer("filters", space: space, among: answers) == "Filtered")
        }
        #expect(ChromeStore.shared.missing == store)
        #expect(await engine.uninstall(details.id))
        #expect(await discard([space]))
    }

    /// Chromium opens one profile for itself, where an extension would escape its space’s proxy and erasure.
    @Test func extensionsStayInSpaces() async throws {
        let workspace = FileManager.default.temporaryDirectory.appending(path: "PlumeExtension-" + UUID().uuidString)
        let folder = workspace.appending(path: "Files", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: workspace) }
        let files = [
            "manifest.json": """
            {"manifest_version": 3, "name": "Burdock", "version": "1", "permissions": ["tabs"],
             "host_permissions": ["<all_urls>"], "background": {"service_worker": "worker.js"}, "action": {}}
            """,
            "worker.js": """
            const ask = () => fetch('https://plume-fixture.invalid/outside').catch(() => {});
            ask();
            chrome.runtime.onInstalled.addListener(ask);
            chrome.tabs.onUpdated.addListener(() => chrome.action.setTitle({title: 'Worked'}));
            """,
        ]
        for (name, text) in files { try Data(text.utf8).write(to: folder.appending(path: name)) }
        let key = Data("Plume space extension".utf8)
        let id = SHA256.hash(data: key).prefix(16).flatMap { [$0 >> 4, $0 & 15] }
            .map { String(UnicodeScalar(97 + $0)) }.joined()
        let script = try #require(Bundle.main.url(forResource: "plume-support", withExtension: "js"))
        let details = try ChromeExtension.prepare(
            folder, id: id, key: key, script: Data(contentsOf: script), chromium: 156)
        let space = UUID()
        let find = ChromeTabs.shared.find
        ChromeTabs.shared.find = { $0 == id ? details : nil }
        defer { ChromeTabs.shared.find = find }
        let restore = try approve(details, folder)
        defer { restore() }
        try #require(await ChromiumEngine.shared.install(id, folder: folder))
        #expect(try await visit(details, in: space).facts == "Worked")

        // The same engine still runs, so this page reports what happened since it started.
        let address = try #require(AddressInput.destination("https://plume-call.invalid/outside"))
        let page = ChromiumPage(
            storage: WebKitStorage(), space: nil, restoration: PageRestoration(address: address, engine: .chromium))
        page.status.scripts = ScriptPolicy.preview(available: true, failure: nil)
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: rect)
        window.contentView = host
        let view = page.open { _ in }
        defer {
            page.close()
            window.contentView = nil
        }
        view.frame = rect
        host.addSubview(view)
        view.layoutSubtreeIfNeeded()
        #expect(try await wait { page.status.decoration.title != nil })
        #expect(page.status.decoration.title == "Outside 0")
        #expect(await ChromiumEngine.shared.uninstall(id))
        #expect(await discard([space]))
    }

    /// Opens the offline page twice in a fresh engine, and reads what the extension says it could do.
    ///
    /// Without a space the page is private.
    private func visit(
        _ details: ChromeExtension, in space: UUID?, waits: Bool = true
    ) async throws -> (facts: String?, title: String?) {
        await ChromiumEngine.shared.finish(within: .seconds(10))
        let tabs = ChromeTabs.shared
        tabs.remove(details.id)
        defer { tabs.remove(details.id) }
        let storage = WebKitStorage()
        storage.engines.temporary = space == nil
        let address = try #require(AddressInput.destination("https://www.example.com/filters"))
        let page = ChromiumPage(
            storage: storage, space: space, restoration: PageRestoration(address: address, engine: .chromium))
        page.status.scripts = ScriptPolicy.preview(available: true, failure: nil)
        let owner = OneWindow()
        let identity = UUID()
        owner.visiblePage = page.status
        page.status.extensionWindow = identity
        tabs.register(owner, id: identity)
        defer { tabs.unregister(identity) }
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: rect)
        window.contentView = host
        let view = page.open { _ in }
        defer {
            page.close()
            window.contentView = nil
        }
        view.frame = rect
        host.addSubview(view)
        view.layoutSubtreeIfNeeded()
        #expect(try await wait { page.status.decoration.title != nil && !page.status.isLoading })
        func facts() -> String? { tabs.button(details, on: page.status).title }
        if waits { #expect(try await wait { facts()?.hasPrefix("Worked") == true }) }
        // A script registered during the first visit runs from the second one.
        page.perform(.reload)
        try await Task.sleep(for: .seconds(2))
        return (facts(), page.status.decoration.title)
    }

    @Test func offlineMicrophone() async throws {
        let address = try #require(AddressInput.destination("https://plume-call.invalid/audio"))
        let initial = PageRestoration(address: address, engine: .chromium)
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: initial)
        let policy = ScriptPolicy.preview(available: true, failure: nil)
        engine.status.scripts = policy
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: rect)
        window.contentView = host
        let view = engine.open { _ in }
        defer { engine.close(); window.contentView = nil }
        view.frame = rect
        host.addSubview(view)
        view.layoutSubtreeIfNeeded()
        let synthetic = Bundle.main.bundleIdentifier?.hasSuffix(".offlineaudit.debug") == true
        let ready = synthetic ? "Ready" : "No simulated devices"
        for _ in 0..<300 where engine.status.decoration.title != ready && engine.status.failure == nil {
            try await Task.sleep(for: .milliseconds(40))
        }
        try #require(engine.status.decoration.title == ready)
        #expect(!engine.status.canAnswerDevice)
        #expect(!engine.status.showsDeviceAccess)
        guard synthetic else { return }
        engine.status.fixtureHardwareAccess = { type in type == .audio }
        engine.status.reserveCall = { true }
        let model = SitePanelModel()
        let surface = try #require(view as? ChromiumView)
        engine.status.location = .web(address, secure: true)
        engine.status.canAnswer = { true }
        model.attach(engine.status)
        defer { model.detach(engine.status) }
        for kind in ["down", "up"] {
            surface.send(ChromiumMessage.mouse) {
                $0["kind"] = kind
                $0["x"] = 40.0
                $0["y"] = 40.0
                $0["button"] = Int64(0)
                $0["clicks"] = Int64(1)
                $0["modifiers"] = Int64(0)
            }
        }
        for _ in 0..<100 where model.question == nil {
            try await Task.sleep(for: .milliseconds(40))
        }
        let prompt = try #require(model.question)
        #expect(prompt.request.resource == .microphone)
        #expect(prompt.request.site == address.authority)
        // The test window stays offscreen. Model the focus return after the native question.
        surface.send(ChromiumMessage.focus) { $0["value"] = true }
        model.answer(prompt, on: engine.status, allow: true)
        let expected = "Audio ready"
        for _ in 0..<300 where engine.status.decoration.title != expected {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(engine.status.decoration.title == expected)
        for _ in 0..<100 where engine.status.showsDeviceAccess { try await Task.sleep(for: .milliseconds(40)) }
        #expect(!engine.status.showsDeviceAccess)
        withExtendedLifetime(policy) {}
    }

    /// Uses the real engine with simulated devices in a saved profile, where the bundled status script runs.
    ///
    /// A site that stops a test stream keeps its answer for that device, and one that changes devices keeps its page.
    @Test func changingDevicesKeepsThePage() async throws {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".offlineaudit.debug") == true else { return }
        let address = try #require(AddressInput.destination("https://plume-call.invalid/devices"))
        let space = UUID()
        let storage = WebKitStorage()
        storage.engines.temporary = false
        let engine = ChromiumPage(
            storage: storage, space: space, restoration: PageRestoration(address: address, engine: .chromium))
        let policy = ScriptPolicy.preview(available: true, failure: nil)
        engine.status.scripts = policy
        engine.status.fixtureHardwareAccess = { _ in true }
        engine.status.reserveCall = { true }
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: rect)
        window.contentView = host
        let view = engine.open { _ in }
        view.frame = rect
        host.addSubview(view)
        view.layoutSubtreeIfNeeded()
        for _ in 0..<300 where engine.status.decoration.title != "Ready" && engine.status.failure == nil {
            try await Task.sleep(for: .milliseconds(40))
        }
        engine.status.location = .web(address, secure: true)
        engine.status.canAnswer = { true }
        let model = SitePanelModel()
        model.attach(engine.status)
        let surface = try #require(view as? ChromiumView)
        surface.send(ChromiumMessage.focus) { $0["value"] = true }
        for kind in ["down", "up"] {
            surface.send(ChromiumMessage.mouse) {
                $0["kind"] = kind
                $0["x"] = 40.0
                $0["y"] = 40.0
                $0["button"] = Int64(0)
                $0["clicks"] = Int64(1)
                $0["modifiers"] = Int64(0)
            }
        }
        var asked: [DeviceRequest.Resource] = []
        func finished() -> Bool {
            let title = engine.status.decoration.title ?? ""
            return title.hasPrefix("Devices") || title.hasPrefix("Stopped") || engine.status.failure != nil
        }
        for _ in 0..<900 where !finished() {
            if let prompt = model.question {
                asked.append(prompt.request.resource)
                model.answer(prompt, on: engine.status, allow: true)
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        let title = engine.status.decoration.title
        let failure = engine.status.failure
        for _ in 0..<150 where engine.status.showsDeviceAccess { try await Task.sleep(for: .milliseconds(40)) }
        let ended = !engine.status.showsDeviceAccess
        model.detach(engine.status)
        engine.close()
        window.contentView = nil
        let erased = await discard([space])
        #expect(failure == nil)
        // First nothing is allowed. A stopped camera test leaves its own answer only. Then both are allowed.
        #expect(title == "Devices prompt prompt prompt granted live granted granted")
        #expect(asked == [.camera, .microphone])
        #expect(ended && erased)
        withExtendedLifetime(policy) {}
    }

    /// Input reaches frames and pages that have no address yet.
    ///
    /// It once ended the whole engine.
    @Test func inputSurvivesFramesWithoutAddress() async throws {
        let address = try #require(AddressInput.destination("https://plume-call.invalid/blank-frames"))
        let initial = PageRestoration(address: address, engine: .chromium)
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: initial)
        let policy = ScriptPolicy.preview(available: true, failure: nil)
        engine.status.scripts = policy
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: rect)
        window.contentView = host
        let view = engine.open { _ in }
        defer { engine.close(); window.contentView = nil }
        view.frame = rect
        host.addSubview(view)
        view.layoutSubtreeIfNeeded()
        let surface = try #require(view as? ChromiumView)
        func press() {
            for kind in ["down", "up"] {
                surface.send(ChromiumMessage.mouse) {
                    $0["kind"] = kind
                    $0["x"] = 40.0
                    $0["y"] = 40.0
                    $0["button"] = Int64(0)
                    $0["clicks"] = Int64(1)
                    $0["modifiers"] = Int64(0)
                }
            }
        }
        func type() {
            for kind in ["rawdown", "up"] {
                surface.send(ChromiumMessage.key) {
                    $0["kind"] = kind
                    $0["code"] = Int64(0)
                    $0["character"] = UInt64(97)
                    $0["unmodified"] = UInt64(97)
                    $0["modifiers"] = Int64(0)
                }
            }
        }
        // The page can't count these. They reach the engine before its first document, as in the original crash.
        for _ in 0..<50 where engine.status.decoration.title?.hasPrefix("Presses") != true {
            type()
            try await Task.sleep(for: .milliseconds(20))
        }
        for _ in 0..<300
        where engine.status.decoration.title?.hasPrefix("Presses") != true && engine.status.failure == nil {
            try await Task.sleep(for: .milliseconds(40))
        }
        try #require(engine.status.failure == nil)
        try #require(engine.status.decoration.title?.hasPrefix("Presses") == true)
        surface.send(ChromiumMessage.focus) { $0["value"] = true }
        for _ in 0..<60 {
            press()
            type()
            try await Task.sleep(for: .milliseconds(15))
        }
        for _ in 0..<100
        where engine.status.decoration.title?.hasPrefix("Presses 60,") != true && engine.status.failure == nil {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(engine.status.failure == nil)
        #expect(engine.status.decoration.title?.hasPrefix("Presses 60,") == true)
        withExtendedLifetime(policy) {}
    }

    @Test func offlineMediaOffer() async throws {
        let address = try #require(AddressInput.destination("https://plume-call.invalid/offer"))
        let initial = PageRestoration(address: address, engine: .chromium)
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: initial)
        let policy = ScriptPolicy.preview(available: true, failure: nil)
        engine.status.scripts = policy
        let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSView(frame: rect)
        window.contentView = host
        let view = engine.open { _ in }
        defer { engine.close(); window.contentView = nil }
        view.frame = rect
        host.addSubview(view)
        view.layoutSubtreeIfNeeded()
        for _ in 0..<300 where engine.status.decoration.title != "Media ready" && engine.status.failure == nil {
            try await Task.sleep(for: .milliseconds(40))
        }
        try #require(engine.status.decoration.title == "Media ready")
        #expect(!engine.status.canAnswerDevice)
        #expect(!engine.status.showsDeviceAccess)
        // Supply only the fixture's foreground and transport evidence. Always deny the real CEF request.
        let model = SitePanelModel()
        let surface = try #require(view as? ChromiumView)
        engine.status.location = .web(address, secure: true)
        engine.status.canAnswer = { true }
        model.attach(engine.status)
        defer { model.detach(engine.status) }
        for kind in ["down", "up"] {
            surface.send(ChromiumMessage.mouse) {
                $0["kind"] = kind
                $0["x"] = 40.0
                $0["y"] = 40.0
                $0["button"] = Int64(0)
                $0["clicks"] = Int64(1)
                $0["modifiers"] = Int64(0)
            }
        }
        for _ in 0..<100 where model.question == nil {
            try await Task.sleep(for: .milliseconds(40))
        }
        let prompt = try #require(model.question)
        #expect(prompt.request.resource == .screen)
        #expect(prompt.request.site == address.authority)
        model.answer(prompt, on: engine.status, allow: false)
        for _ in 0..<100 where engine.status.decoration.title != "NotAllowedError" {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(engine.status.decoration.title == "NotAllowedError")
        #expect(!engine.status.showsDeviceAccess)
        withExtendedLifetime(policy) {}
    }

    /// Retiring the old call must leave the new document usable.
    @Test(arguments: ["https://calls.example/check", "https://calls.example/room", "https://next.example/"])
    func navigateAfterMicrophone(_ destination: String) async throws {
        let address = try #require(AddressInput.destination("https://calls.example/room"))
        let next = try #require(AddressInput.destination(destination))
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: nil)
        let model = BrowserModel(engine: engine)
        let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { _ in model }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        try #require(tabs.visitFromStart(address))
        let id = try #require(tabs.selected?.id)
        // Deliver the engine's ordered events without mounting the view or accessing a device.
        let view = try #require(model.open() as? ChromiumView)
        let page = engine.status
        let permissions = SitePanelModel()
        permissions.attach(page)
        func send(_ operation: String, _ fill: (inout XPCDictionary) -> Void = { _ in }) {
            var event = XPCDictionary()
            fill(&event)
            engine.receive(operation, ChromiumEvent(ChromiumSnapshot(event)))
        }
        send(ChromiumMessage.state) {
            $0["url"] = address.url.absoluteString
            $0["secure"] = true
        }
        view.onFirstFrame?()
        let request = try #require(
            DeviceRequest(
                location: page.location, origin: address.authority, frame: address.authority,
                embedded: false, resource: .microphone))
        try #require(page.beginCall(request))
        send("capture") {
            $0["audio"] = true
            $0["video"] = false
        }
        tabs.add()
        permissions.detach(page)
        #expect(tabs.calls.first === page && page.microphone && !page.canAnswerDevice)
        #expect(page.microphoneAccess && !page.cameraAccess && !page.screenAccess)
        #expect(await engine.prepareForSleep(allowPicture: false) == nil)
        tabs.select(id)
        permissions.attach(page)
        #expect(tabs.current?.navigation === page && page.microphone && page.failure == nil)

        send(ChromiumMessage.state) {
            $0["url"] = address.url.absoluteString + "#speakers"
            $0["secureCall"] = true
        }
        #expect(page.microphone && tabs.calls.first === page)
        send(ChromiumMessage.state) {
            $0["url"] = address.url.absoluteString
            $0["secureCall"] = true
        }
        // An unanswered question must not survive a reload at the same address.
        page.canAnswer = { true }
        send("media") {
            $0["url"] = address.url.absoluteString
            $0["devices"] = Int64(8)
            $0["id"] = Int64(3)
        }
        let prompt = try #require(permissions.question)
        send(ChromiumMessage.state) { $0["loading"] = true }
        #expect(permissions.question == prompt)
        send("mainNavigation")
        #expect(permissions.question == nil)
        #expect(tabs.calls.first === page)
        send("callDocumentEnded")
        send(ChromiumMessage.state) {
            $0["url"] = next.url.absoluteString
            $0["secure"] = true
        }
        send(ChromiumMessage.state) { $0["loading"] = false }
        permissions.answer(prompt, on: page, allow: true)
        #expect(tabs.calls.isEmpty && !page.showsDeviceAccess)
        try #require(model.phase == .ready && page.failure == nil)
        #expect(page.location == .web(next, secure: true) && !page.isLoading)
        // An unexpected track cannot reuse the previous document's approval.
        send("capture") {
            $0["audio"] = true
            $0["video"] = false
        }
        #expect(page.failure == .callEnded && model.phase == .failed)
    }

    @Test(arguments: [true, false])
    func backgroundCallRevocation(quit: Bool) async throws {
        let address = try #require(AddressInput.destination("calls.example"))
        let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        try #require(tabs.visitFromStart(address))
        let page = try #require(tabs.current?.navigation)
        page.engine = .chromium
        page.location = .web(address, secure: true)
        page.allowsTabPicture = true
        let permissions = SitePanelModel()
        permissions.attach(page)
        var stopped = false
        page.stopCapture = { stopped = true }
        for resource in [DeviceRequest.Resource.both, .screen] {
            let request = try #require(
                DeviceRequest(
                    location: page.location, origin: address.authority,
                    frame: address.authority, embedded: false, resource: resource))
            try #require(page.beginCall(request))
        }
        page.chromiumCapture(video: true, audio: true)
        #expect(page.screenAccess && page.microphone && page.pictureIdentity == nil)
        #expect(page.microphoneAccess && page.cameraAccess)
        tabs.add()
        permissions.detach(page)
        #expect(!stopped && tabs.calls.first === page)
        if quit { permissions.showingQuitWarning = true } else { permissions.reset(address.authority) }
        #expect(stopped && tabs.calls.isEmpty)
    }

    /// Closing the originating tab releases even a still-pending system grant.
    @Test func closeHiddenCaptureTab() async throws {
        let address = try #require(AddressInput.destination("calls.example"))
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: nil)
        let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { _ in BrowserModel(engine: engine) }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        try #require(tabs.visitFromStart(address))
        let source = try #require(tabs.selected?.id)
        let page = engine.status
        _ = engine.open { _ in }
        page.location = .web(address, secure: true)
        let request = try #require(
            DeviceRequest(
                location: page.location, origin: address.authority, frame: address.authority,
                embedded: false, resource: .camera))
        try #require(page.beginCall(request))
        tabs.add()
        #expect(tabs.calls.first === page && page.cameraAccess && !page.microphoneAccess)
        tabs.close(source)
        #expect(tabs.calls.isEmpty && !page.showsDeviceAccess && !page.cameraAccess)
    }

    @Test func privateTabsCannotReserveCapture() async throws {
        let address = try #require(AddressInput.destination("calls.example"))
        let tabs = TabsModel(store: nil, usesStartPage: true) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        try #require(tabs.visitFromStart(address))
        let page = try #require(tabs.current?.navigation)
        page.engine = .chromium
        page.location = .web(address, secure: true)
        let request = try #require(
            DeviceRequest(
                location: page.location, origin: address.authority,
                frame: address.authority, embedded: false, resource: .screen))
        #expect(!page.beginCall(request))
        #expect(!page.showsDeviceAccess && tabs.calls.isEmpty)
    }

    @Test func exactMediaMasks() {
        #expect(DeviceRequest.Resource.chromium(1) == .microphone)
        #expect(DeviceRequest.Resource.chromium(2) == .camera)
        #expect(DeviceRequest.Resource.chromium(3) == .both)
        #expect(DeviceRequest.Resource.chromium(8) == .screen)
        for mask: Int64 in [-1, 0, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15, 16, .max] {
            #expect(DeviceRequest.Resource.chromium(mask) == nil)
        }
    }

    @Test func callSurvivesSwitchAndStopsFromAnotherTab() async throws {
        let address = try #require(AddressInput.destination("calls.example"))
        let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        try #require(tabs.visitFromStart(address))
        let page = try #require(tabs.current?.navigation)
        page.engine = .chromium
        page.location = .web(address, secure: true)
        let permissions = SitePanelModel()
        permissions.attach(page)
        var stops = 0
        page.stopCapture = { stops += 1 }
        let request = try #require(
            DeviceRequest(
                location: page.location, origin: address.authority,
                frame: address.authority, embedded: false, resource: .screen))
        try #require(page.beginCall(request))
        page.chromiumCapture(video: true, audio: false)
        #expect(!page.camera && page.screenAccess)
        let updated = try #require(AddressInput.destination("https://calls.example/room#presenting"))
        page.location = .web(updated, secure: true)
        #expect(stops == 0 && page.screenAccess)
        tabs.add()
        permissions.detach(page)
        #expect(stops == 0 && tabs.calls.first === page)
        #expect(!page.canAnswerDevice)
        try #require(tabs.visitFromStart(address))
        let other = try #require(tabs.current?.navigation)
        other.engine = .chromium
        other.location = page.location
        var otherStops = 0
        other.stopCapture = { otherStops += 1 }
        try #require(other.beginCall(request))
        other.chromiumCapture(video: true, audio: false)
        #expect(tabs.calls.count == 2 && tabs.calls.first === page && tabs.calls.last === other)
        #expect(stops == 0 && page.screenAccess)
        // Ending one call leaves the other running, whichever started first.
        page.endCall()
        #expect(stops == 1 && otherStops == 0 && tabs.calls.count == 1 && tabs.calls.first === other)
        try #require(page.beginCall(request) == false)
        other.chromiumCapture(video: false, audio: false)
        #expect(tabs.calls.isEmpty && !other.showsDeviceAccess)
        page.chromiumCapture(video: true, audio: false)
        #expect(stops == 2)
    }

    @Test func engineRules() throws {
        let first = EngineChoice(available: true)
        let second = EngineChoice(available: true)
        let address = try #require(AddressInput.destination("coast.example"))
        let port = try #require(AddressInput.destination("https://coast.example:444"))
        first.standard = .chromium
        first.set(.webKit, for: "coast.example")
        #expect(first.engine(for: address) == .webKit)
        #expect(first.engine(for: port) == .chromium)
        #expect(second.engine(for: port) == .webKit)
        #expect(first.engine(for: nil) == .webKit)
        first.set(nil, for: "coast.example")
        #expect(first.engine(for: address) == .chromium)
        #expect(EngineChoice(available: false).engine(for: address) == .webKit)
    }

    @Test func submittedSiteOverride() async throws {
        let storage = WebKitStorage()
        let first = try #require(AddressInput.destination("coast.example"))
        let next = try #require(AddressInput.destination("https://other.example/path"))
        storage.engines.set(.chromium, for: next.authority)
        var loads: [WebAddress?] = []
        let tabs = TabsModel(store: nil, usesStartPage: true) { request in
            loads.append(request.address)
            let page = FakeTabPage()
            page.navigation.privacyStore = storage
            return page
        }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        try #require(tabs.visitFromStart(first))
        let original = try #require(tabs.current?.navigation)
        original.location = .web(first, secure: true)
        #expect(original.routeSubmission?(next) == true)
        #expect(loads == [first, next])
        #expect(original.routeSubmission?(next) == false)
    }

    @Test func deniedInput() throws {
        var raw = XPCDictionary()
        raw["value"] = Double.infinity
        raw["devices"] = Int64(4)
        raw["name"] = String(repeating: "é", count: 300)
        let event = ChromiumEvent(ChromiumSnapshot(raw))
        #expect(event.number("value", in: 0...1) == nil)
        #expect(event.integer("devices", in: 1...3) == nil)
        #expect(event.string("name", limit: 512) == nil)
        #expect(ChromiumPage.reason(-202) == .certificate)
        #expect(ChromiumPage.connection(-202) == .issuer)
        #expect(!ChromiumPage.permitsHTTP(-202))
        #expect(!ChromiumPage.permitsHTTP(-130))
        #expect(ChromiumPage.permitsHTTP(-102))
    }

    @Test func restrictions() async throws {
        let policy = ScriptPolicy(read: { ["coast.example:443"] }, write: { _ in throw LocalStorage.Failure.invalid })
        await policy.prepare()
        policy.set("other.example", allow: false)
        await policy.flush()
        #expect(policy.restricted == ["coast.example", "other.example"])
        let plain = try #require(URL(string: "http://another.example"))
        #expect(!ScriptPolicy.allows(plain, using: policy))
        #expect(!ScriptPolicy.allows(WebAddress.submitted(plain)?.url, using: nil))
    }
}
