import AppKit
import CryptoKit
import IOSurface
import PDFKit
import Testing
import UniformTypeIdentifiers
import XPC
@testable import Plume

/// Runs call pages in the real engine with fixed in-memory documents and no network or hardware.
@MainActor @Suite(.serialized) struct ChromiumCallTests {
    /// One mounted offline page, whose engine is released on close.
    private final class Fixture {
        let engine: ChromiumPage
        private let host: ChromiumTestWindow
        var window: NSWindow { host.window }
        private let policy: ScriptPolicy

        init(
            _ path: String, storage: WebKitStorage = WebKitStorage(),
            scripts: ScriptPolicy = .preview(available: true, failure: nil)
        ) throws {
            policy = scripts
            let address = try #require(AddressInput.destination("https://plume-call.invalid/" + path))
            engine = ChromiumPage(
                storage: storage, space: nil, restoration: PageRestoration(address: address, engine: .chromium))
            engine.status.scripts = policy
            host = ChromiumTestWindow(engine)
        }

        var title: String? { engine.status.decoration.title }

        func wait(for prefix: String) async throws {
            for _ in 0..<300 where title?.hasPrefix(prefix) != true && engine.status.failure == nil {
                try await Task.sleep(for: .milliseconds(40))
            }
            let failure = engine.status.failure.map { "\($0)" } ?? "no failure"
            try #require(title?.hasPrefix(prefix) == true, "The page reported \(title ?? "nothing") and \(failure)")
        }

        /// Gives the page the trusted click Chromium requires.
        func click() throws {
            try mouse("down", y: 40)
            try mouse("up", y: 40)
        }

        func mouse(_ kind: String, y: Double, button: Int64 = 0) throws {
            let view = try #require(window.contentView?.subviews.first as? ChromiumView)
            view.send(ChromiumMessage.mouse) {
                $0["kind"] = kind
                $0["x"] = 60.0
                $0["y"] = y
                $0["button"] = button
                $0["clicks"] = Int64(1)
                // Chromium's own flags for a held left or right button.
                $0["modifiers"] = UInt64(kind == "up" ? 0 : button == 2 ? 1 << 6 : 1 << 4)
            }
        }

        func close() { host.close() }
    }

    /// The host runs many tests under one AppKit autorelease pool.
    @Test func closedFixtureReleasesItsWindow() async throws {
        weak var window: NSWindow?
        do {
            let page = try Fixture("priority")
            defer { page.close() }
            window = page.window
            try await page.wait(for: "Priority")
        }
        for _ in 0..<50 where window != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(window == nil)
    }

    /// At background priority Chromium's audio misses its deadlines, which sounds like bumps in a call.
    @Test func openPageKeepsEngineResponsive() async throws {
        let page = try Fixture("priority")
        defer { page.close() }
        try await page.wait(for: "Priority")
        let priority = try #require(page.title.flatMap { Int($0.dropFirst("Priority ".count)) })
        // macOS runs background work at 4. Ordinary apps start at 31.
        #expect(priority >= 31)
    }

    /// A new engine has the certificate list well before the wait for it ends, so the first website is checked.
    @Test func theCertificateListComesFirst() async throws {
        let lists = SecurityListTests()
        let list = try lists.read(lists.package("11009"))
        await ChromiumEngine.shared.finish()
        let page = try Fixture("priority")
        defer { page.close() }
        // macOS can hold back a service that just ended for longer than Plume waits. That is reported, never hidden.
        let early = await ChromiumEngine.shared.use(list)
        #expect(early == .confirmed || early == .late)
        for _ in 0..<3000 where ChromiumEngine.shared.version == nil { try await Task.sleep(for: .milliseconds(5)) }
        // From here on the wait starts when the list is sent, and only the engine’s own answer counts.
        let sent = ContinuousClock.now
        let delivery = await ChromiumEngine.shared.use(list)
        #expect(delivery == .confirmed)
        #expect(sent.duration(to: .now) < ChromiumEngine.listLimit)
        try await page.wait(for: "Priority")
    }

    /// A page that never opened says nothing about the one on screen, whatever its own check found.
    @Test func aCheckNeverMarksAnotherPage() async throws {
        let page = try Fixture("priority")
        defer { page.close() }
        try await page.wait(for: "Priority")
        page.engine.status.threatChecked = true
        page.engine.status.threatFailure = .quota
        var event = XPCDictionary()
        event["id"] = Int64(900)
        event["url"] = "https://plume-call.invalid/other"
        page.engine.receive("lookup", ChromiumEvent(ChromiumSnapshot(event)))
        #expect(page.engine.status.checkingThreat)
        for _ in 0..<200 where page.engine.status.checkingThreat { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!page.engine.status.checkingThreat)
        #expect(page.engine.status.threatChecked)
        #expect(page.engine.status.threatFailure == .quota)
    }

    /// A site without scripts has none in any profile that is open.
    ///
    /// A space can have a saved and a temporary one at the same time.
    @Test func blockedScriptsReachEveryProfile() async throws {
        let rules = ScriptPolicy()
        await rules.prepare()
        let first = try Fixture("priority", scripts: rules)
        defer { first.close() }
        let second = try Fixture("priority", scripts: rules)
        defer { second.close() }
        try await first.wait(for: "Priority")
        try await second.wait(for: "Priority")
        #expect(first.engine.context != second.engine.context)
        rules.set("plume-call.invalid", allow: false)
        await rules.flush()
        // Only the engine’s own rule counts here. The new documents have the same address, and their script would run.
        for page in [first, second] { ChromiumEngine.shared.send(ChromiumMessage.reload, page: page.engine.identifier) }
        for page in [first, second] {
            for _ in 0..<150 where page.title != "Measuring" { try await Task.sleep(for: .milliseconds(20)) }
        }
        // The script waits 2.5 seconds before it writes the title.
        try await Task.sleep(for: .milliseconds(3500))
        #expect(first.title == "Measuring")
        #expect(second.title == "Measuring")
    }

    /// The engine's own events must renew the document for a visit, whatever order Chromium reports them in.
    @Test func navigationRenewsDocument() async throws {
        let page = try Fixture("offer")
        defer { page.close() }
        for _ in 0..<300 where page.title == nil { try await Task.sleep(for: .milliseconds(40)) }
        let document = page.engine.status.searchIdentity
        page.engine.perform(.visit(try #require(AddressInput.destination("https://plume-call.invalid/priority"))))
        try await page.wait(for: "Priority")
        #expect(page.engine.status.searchIdentity != document)
    }

    /// A covered window stops drawing, even after switching tabs underneath it.
    @Test func coveredWindowStopsDrawing() async throws {
        let page = try Fixture("visibility")
        defer { page.close() }
        try await page.wait(for: "visible")
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        view.cover(true)
        try await page.wait(for: "hidden")
        view.isHidden = true
        view.isHidden = false
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.title == "hidden")
        view.cover(false)
        try await page.wait(for: "visible")
    }

    /// Assistive apps find a page's parts in the right places, and nothing is collected before one asks.
    @Test func assistiveAppsReadThePage() async throws {
        let page = try Fixture("reading")
        defer { page.close() }
        try await page.wait(for: "Readable")
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        #expect(!view.reader.active)
        #expect(view.reader.page == nil)

        _ = view.accessibilityChildren()
        let near = try await Self.element("Book", .button, in: view)
        let frame = near.accessibilityFrame()
        let expected = page.window.convertToScreen(
            view.convert(NSRect(x: 40, y: view.isFlipped ? 300 : 140, width: 200, height: 40), to: nil))
        #expect(abs(frame.minX - expected.minX) <= 1 && abs(frame.minY - expected.minY) <= 1)
        #expect(abs(frame.width - 200) <= 1 && abs(frame.height - 40) <= 1)

        let heading = try await Self.element("Morning ferry", .headingRole, in: view)
        #expect(heading.accessibilityValue() as? Int == 2)
        _ = try await Self.element("Heron walks", .link, in: view)
        let field = try await Self.element("Name on the ticket", .textField, in: view)
        #expect(field.accessibilityValue() as? String == "Ada")
        let sold = try await Self.element("Sold out", .button, in: view)
        #expect(!sold.isAccessibilityEnabled())
        #expect(!sold.accessibilityPerformPress())
        for _ in 0..<100 where !Self.words(in: view).contains("Harbour map") {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(Self.words(in: view).contains("Harbour map"))

        let hit = view.accessibilityHitTest(NSPoint(x: frame.midX, y: frame.midY)) as? PageElement
        #expect(hit === near)
        #expect((near.accessibilityParent() as? PageElement)?.accessibilityRole() == .webAreaRole)
        #expect(near.accessibilityWindow() as? NSWindow === page.window)

        let rotor = try #require(view.reader.page?.accessibilityCustomRotors().first { $0.type == .heading })
        let search = NSAccessibilityCustomRotor.SearchParameters()
        search.searchDirection = .next
        #expect(view.reader.rotor(rotor, resultFor: search)?.targetElement === heading)
        search.filterString = "evening"
        #expect(view.reader.rotor(rotor, resultFor: search) == nil)

        #expect(near.accessibilityPerformPress())
        try await page.wait(for: "Pressed near")
        let far = try await Self.element("Return", .button, in: view)
        #expect(far.accessibilityPerformPress())
        try await page.wait(for: "Pressed far")
    }

    /// Every element below the page, in reading order.
    ///
    /// Chromium starts again under an open page, as it does after an extension changed.
    @Test func aRestartedPageAnswersAgain() async throws {
        let page = try Fixture("reading")
        defer { page.close() }
        try await page.wait(for: "Readable")
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        _ = view.accessibilityChildren()
        let old = try await Self.element("Book", .button, in: view)
        #expect(page.window.makeFirstResponder(view))
        var told: [String] = []
        let send = view.send
        view.send = { operation, fill in
            told.append(operation)
            send(operation, fill)
        }
        ChromiumEngine.shared.restart()
        for _ in 0..<3000 where view.reader.page != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(view.reader.page == nil && view.reader.active)
        // Nobody asks again. The new page has to describe itself and learn that it has the keyboard.
        let new = try await Self.element("Book", .button, in: view)
        #expect(new !== old)
        #expect(told.contains(ChromiumMessage.focus) && told.contains(ChromiumMessage.outline))
    }

    /// The answer to one search can start the next, as typing quickly does.
    @Test func aSearchStartedByAnAnswerIsAnsweredToo() async throws {
        let page = try Fixture("reading")
        defer { page.close() }
        try await page.wait(for: "Readable")
        let find = try #require(page.engine.status.find)
        var answers: [String] = []
        find("ferry", false) { found in
            answers.append("ferry \(found)")
            find("no such word", false) { answers.append("missing \($0)") }
        }
        for _ in 0..<250 where answers.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(answers == ["ferry true", "missing false"])
        // A newer search ends the one before it, and an empty one ends at once.
        find("ferry", false) { answers.append("replaced \($0)") }
        find("", false) { answers.append("empty \($0)") }
        #expect(answers.suffix(2) == ["replaced false", "empty false"])
    }

    private static func elements(in view: ChromiumView) -> [PageElement] {
        var found: [PageElement] = []
        var pending = view.reader.page.map { [$0] } ?? []
        while let next = pending.popLast(), found.count < 500 {
            found.append(next)
            pending += (next.accessibilityChildren() as? [PageElement] ?? []).reversed()
        }
        return found
    }

    private static func words(in view: ChromiumView) -> String {
        elements(in: view).compactMap { $0.accessibilityValue() as? String }.joined(separator: " ")
    }

    private static func element(
        _ name: String, _ role: NSAccessibility.Role, in view: ChromiumView
    ) async throws -> PageElement {
        for _ in 0..<250 {
            let match = elements(in: view).first { $0.accessibilityLabel() == name && $0.accessibilityRole() == role }
            if let match { return match }
            try await Task.sleep(for: .milliseconds(40))
        }
        let seen = elements(in: view).map {
            "\($0.accessibilityRole()?.rawValue ?? "?") \($0.accessibilityLabel() ?? "")"
        }
        throw Missing(name: name, seen: seen)
    }

    private struct Missing: Error {
        let name: String
        let seen: [String]
    }

    /// The engine copies only what changed, so every shown surface must still have caught up with all of it.
    @Test func smallChangesReachTheScreen() async throws {
        let page = try Fixture("squares")
        defer { page.close() }
        try await page.wait(for: "Painted")
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        var wrong = [Int](0..<48)
        for _ in 0..<50 where !wrong.isEmpty {
            try await Task.sleep(for: .milliseconds(40))
            let surface = try #require(view.shownSurface)
            wrong = Self.wrongSquares(in: surface)
        }
        #expect(wrong.isEmpty, "Squares \(wrong) never arrived")
    }

    /// Finds squares whose middle doesn't show mostly red, green or blue, in that order.
    private static func wrongSquares(in surface: IOSurfaceRef) -> [Int] {
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let row = IOSurfaceGetBytesPerRow(surface)
        let scale = IOSurfaceGetWidth(surface) / 640
        let pixels = unsafe UnsafeRawBufferPointer(
            start: IOSurfaceGetBaseAddress(surface), count: row * IOSurfaceGetHeight(surface))
        return (0..<48).filter { square in
            let x = (square % 8 * 80 + 40) * scale
            let y = (square / 8 * 80 + 40) * scale
            // The bytes are blue, green, red.
            let color = (0..<3).map { unsafe pixels[y * row + x * 4 + 2 - $0] }
            return color.indices.contains { ($0 == square % 3) != (color[$0] > 128) }
        }
    }

    /// A website can't take over the display without a click or while its window isn't active.
    @Test func fullScreenNeedsActiveWindow() async throws {
        let page = try Fixture("fullscreen")
        defer { page.close() }
        page.engine.status.makeFullScreenNotice = { _, _, _ in NSView() }
        try await page.wait(for: "Refused")
        try page.click()
        try await page.wait(for: "Returned")
        #expect(page.engine.status.exitWebsite == nil)
        #expect(page.window.contentView?.subviews.first is ChromiumView)
    }

    /// The page sees a shortcut first.
    ///
    /// The browser gets only the ones it leaves alone, and each just once.
    @Test func shortcutsReachThePageFirst() async throws {
        let page = try Fixture("keys")
        defer { page.close() }
        try await page.wait(for: "Keys")
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        var returned: [String] = []
        view.onUnusedShortcut = { returned.append($0.charactersIgnoringModifiers ?? "") }
        page.window.makeFirstResponder(view)
        func press(_ key: String, _ code: UInt16) throws {
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                    windowNumber: page.window.windowNumber, context: nil, characters: key,
                    charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            #expect(view.performKeyEquivalent(with: event))
        }
        try press("d", 2)
        try press("f", 3)
        try press("d", 2)
        try press("p", 35)
        for _ in 0..<100 where returned.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        try await page.wait(for: "Seen dfdp")
        #expect(returned == ["f", "p"])
        view.shielded = true
        view.shielded = false
        view.unused(2)
        #expect(returned == ["f", "p"])
    }

    /// Another site's address never stays above the picture of the previous one.
    @Test func newSiteClearsOldPicture() async throws {
        let page = try Fixture("keys")
        defer { page.close() }
        try await page.wait(for: "Keys")
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        func color() -> [UInt8]? {
            guard let surface = view.shownSurface, IOSurfaceLock(surface, .readOnly, nil) == 0 else { return nil }
            defer { IOSurfaceUnlock(surface, .readOnly, nil) }
            let base = unsafe IOSurfaceGetBaseAddress(surface).assumingMemoryBound(to: UInt8.self)
            let start = IOSurfaceGetBytesPerRow(surface) * (IOSurfaceGetHeight(surface) / 2) + 400
            return unsafe [base[start + 2], base[start + 1], base[start]]
        }
        for _ in 0..<100 where color() != [255, 0, 0] { try await Task.sleep(for: .milliseconds(20)) }
        #expect(color() == [255, 0, 0])
        page.engine.perform(.visit(try #require(AddressInput.destination("https://www.example.com/stalled"))))
        func host() -> String? {
            if case .web(let address, _) = page.engine.status.location { address.url.host() } else { nil }
        }
        for _ in 0..<500 where host() != "www.example.com" { try await Task.sleep(for: .milliseconds(5)) }
        try #require(host() == "www.example.com")
        // An extension can't copy the old site under the new address, not even for a moment.
        #expect(view.picture() == nil)
        try await Task.sleep(for: .milliseconds(400))
        #expect(view.shownSurface == nil && view.picture() == nil)
        for _ in 0..<300 where color() != [0, 0, 255] { try await Task.sleep(for: .milliseconds(20)) }
        #expect(color() == [0, 0, 255])
        #expect(view.picture() != nil)
    }

    /// Pages see the Mac's first language, not a fixed English one, and run at the display's pace.
    @Test func languageAndPace() async throws {
        let page = try Fixture("pace")
        defer { page.close() }
        page.window.orderFrontRegardless()
        let first = try #require(Locale.preferredLanguages.first)
        let base = try #require(Locale(identifier: first).language.languageCode?.identifier)
        try await page.wait(for: base)
        let pace = try #require(page.title?.split(separator: " ").last.flatMap { Int($0) })
        #expect(pace <= (page.window.screen?.maximumFramesPerSecond ?? 60) + 2)

        // A faster display needs no new page.
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        view.send(ChromiumMessage.resize) {
            $0["width"] = Int64(640)
            $0["height"] = Int64(480)
            $0["scale"] = Double(page.window.backingScaleFactor)
            $0["rate"] = Int64(120)
        }
        try page.click()
        try await page.wait(for: "Again")
        let faster = try #require(page.title?.split(separator: " ").last.flatMap { Int($0) })
        #expect(faster > 90)
    }

    /// A page's own item can reach another part of the page, and returns if it is dropped elsewhere.
    @Test(arguments: [(260.0, "Dropped heron"), (440.0, "Returned")])
    func dragInsidePage(end: Double, outcome: String) async throws {
        let page = try Fixture("drag")
        defer { page.close() }
        try await page.wait(for: "Ready")
        try page.mouse("down", y: 50)
        // A quick flick ends before the engine reports the drag, and must still arrive.
        for step in stride(from: 54.0, through: end, by: 12) { try page.mouse("move", y: step) }
        try page.mouse("up", y: end)
        try await page.wait(for: outcome)
    }

    /// Files from another app arrive as private copies, and only where the page asks for them.
    @Test func dropFiles() async throws {
        let page = try Fixture("drag")
        defer { page.close() }
        try await page.wait(for: "Ready")
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let note = folder.appending(path: "note.txt")
        try Data("marsh".utf8).write(to: note)
        let drag = FileDrag([note], at: view.convert(CGPoint(x: 60, y: 260), to: nil))
        defer { drag.draggingPasteboard.releaseGlobally() }

        var received: [URL]?
        view.onDrop = { item, _ in if case .files(let files) = item { received = files } }
        view.canReceiveFiles = { false }
        #expect(view.draggingEntered(drag) == [] && !view.performDragOperation(drag))
        #expect(received == nil)

        view.canReceiveFiles = { true }
        _ = view.draggingEntered(drag)
        try await page.wait(for: "Over 1")
        for _ in 0..<50 where view.draggingUpdated(drag) != .copy {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(view.performDragOperation(drag))
        #expect(received?.map(\.lastPathComponent) == ["note.txt"])

        let inputs = try #require(ChromiumUpload.capture([note]))
        let copies = try await ChromiumUpload.prepare(inputs, page: page.engine.identifier, budget: 1024)
        for address in ["https://plume-call.invalid/other", "https://plume-call.invalid/drag"] {
            // Every drop follows its own hover, and a refused one ends it.
            _ = view.draggingEntered(drag)
            for _ in 0..<50 where view.draggingUpdated(drag) != .copy {
                try await Task.sleep(for: .milliseconds(20))
            }
            view.send(ChromiumMessage.drag) {
                $0["kind"] = "drop"
                $0["url"] = address
                $0["x"] = 60.0
                $0["y"] = 260.0
                copies.attach(to: &$0)
            }
            if address.hasSuffix("other") {
                try await Task.sleep(for: .milliseconds(300))
                #expect(page.title == "Over 1")
            }
        }
        try await page.wait(for: "Received note.txt=marsh")

        let folders = FileDrag([folder], at: drag.draggingLocation)
        defer { folders.draggingPasteboard.releaseGlobally() }
        #expect(!view.performDragOperation(folders))
    }

    /// A page with an embedded website takes a drop on itself, and nothing dropped on that website.
    @Test(arguments: [(60.0, true), (380.0, false)])
    func dropBesideEmbeddedSite(x: Double, arrives: Bool) async throws {
        let page = try Fixture("drag-frame")
        defer { page.close() }
        try await page.wait(for: "Ready")
        for _ in 0..<200 where page.engine.status.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        // The page accepts the item over its own tray first. Only the release can be over the embedded website.
        for kind in ["enter", "over"] {
            view.send(ChromiumMessage.drag) {
                $0["kind"] = kind
                $0["plain"] = true
                $0["x"] = 60.0
                $0["y"] = 260.0
            }
        }
        try await page.wait(for: "Over 1")
        view.send(ChromiumMessage.drag) {
            $0["kind"] = "drop"
            $0["url"] = "https://plume-call.invalid/drag-frame"
            $0["x"] = x
            $0["y"] = 260.0
            $0["text"] = "heron"
        }
        if arrives { return try await page.wait(for: "Dropped heron") }
        try await Task.sleep(for: .milliseconds(500))
        #expect(page.title == "Over 1")
    }

    /// A page opens the file picker beside an embedded website, which can't open it however it gets a click or a key.
    ///
    /// The pages run side by side, because Chromium's own limit makes each one wait. The website that blocks its thread
    /// has a process of its own, so the others keep running.
    @Test func uploadBesideEmbeddedSite() async throws {
        let modes = ["press", "cover", "shrink", "steal", "closed", "closed-decoy", "closed-open", "freeze"]
        try await withThrowingTaskGroup(of: Void.self) { group in
            for mode in modes {
                let site = mode == "freeze" ? "www.example.com" : "ads.plume-call.invalid"
                group.addTask { try await upload(mode, beside: site) }
            }
            try await group.waitForAll()
        }
    }

    /// Lets one embedded website try to open the picker, then uses the page's own button.
    private func upload(_ mode: String, beside site: String) async throws {
        let path = "upload-frame?mode=\(mode)&site=\(site)"
        let page = try Fixture(path)
        defer { page.close() }
        var asked = 0
        page.engine.status.canAnswer = { true }
        page.engine.status.pickFiles = { _, _, _ in
            asked += 1
            return nil
        }
        try await page.wait(for: "Ready")
        // An in-memory page has no certificate, so give it the proof a real one would have.
        let address = try #require(AddressInput.destination("https://plume-call.invalid/" + path))
        for _ in 0..<200 where page.engine.status.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        func click(_ y: Double) async throws {
            page.engine.status.location = .web(address, secure: true)
            try page.mouse("down", y: y)
            try await Task.sleep(for: .milliseconds(40))
            try page.mouse("up", y: y)
        }
        if mode == "freeze" { try await Task.sleep(for: .milliseconds(600)) }
        try await click(mode == "cover" ? 40 : 260)
        if mode == "steal" {
            // The click's own time must be over, so only the key can open anything.
            try await Task.sleep(for: .seconds(7))
            let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
            for kind in ["rawdown", "char", "up"] {
                view.send(ChromiumMessage.key) {
                    $0["kind"] = kind
                    $0["code"] = Int64(49)
                    $0["character"] = UInt64(32)
                    $0["unmodified"] = UInt64(32)
                }
            }
        }
        try await Task.sleep(for: .seconds(1))
        // A click on the page itself doesn't clear the embedded website's.
        if mode != "cover" { try await click(40) }
        try await Task.sleep(for: .seconds(mode == "freeze" ? 16 : 11))
        let refused = page.title?.split(separator: " ").last.flatMap { Int($0) } ?? 0
        #expect(refused > 0, "\(mode) never got to ask")
        // Without that proof Plume refuses by itself, and an attack would only look harmless.
        #expect(page.engine.status.secureSite != nil)
        #expect(asked == 0, "\(mode) opened the picker")
        guard mode != "cover" else { return }
        try await click(40)
        for _ in 0..<150 where asked == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(asked == 1, "The page's own button after \(mode)")
    }

    /// Only a web address, text and a real picture can leave a page.
    @Test func dragOutOfPage() throws {
        // The smallest valid PNG, one transparent point.
        let png = try #require(
            Data(
                base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mN"
                    + "kYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="))
        for (name, expected) in [
            ("heron.jpg", "heron.png"), ("../../.profile", "profile.png"),
            ("run.command\u{202E}gpj.png", "run.command gpj.png"),
            ("...", "Tide pool.png"),
        ] {
            let file = try #require(ChromiumDragItem.picture(png, named: name, title: "Tide pool"))
            #expect(file.name == expected)
            #expect(file.type == .png)
        }
        for (start, type) in [
            ("GIF89a", UTType.gif), ("RIFF\0\0\0\0WEBP", .webP), ("\0\0\0\u{20}ftypavif", UTType("public.avif")),
            ("#!/bin/sh", nil), ("RIFF\0\0\0\0WAVE", nil), ("<svg", nil), ("", nil),
        ] {
            #expect(ChromiumDragItem.picture(Data(start.utf8), named: "heron.png", title: nil)?.type == type)
        }
        // Two letters aren't enough for a BMP.
        #expect(ChromiumDragItem.picture(Data("BM; rm -rf example text".utf8), named: "a", title: nil) == nil)
        let bitmap = Data([0x42, 0x4D, 70, 0, 0, 0, 0, 0, 0, 0, 54, 0, 0, 0, 40, 0, 0, 0])
        let picture = try #require(ChromiumDragItem.picture(bitmap, named: "a", title: nil))
        #expect(picture.type == .bmp)
        // The dropped file is a download, so macOS checks it like one, and never replaces another.
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".bmp")
        defer { try? FileManager.default.removeItem(at: file) }
        try picture.save(to: file)
        #expect(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?.isEmpty == false)
        #expect(throws: (any Error).self) { try picture.save(to: file) }
        #expect(try Data(contentsOf: file) == bitmap)
    }

    /// The engine writes every page into Plume's private folder, and refuses another document or folder.
    @Test func printWholeDocument() async throws {
        let page = try Fixture("print")
        defer { page.close() }
        try await page.wait(for: "Ticket")
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        for address in ["https://plume-call.invalid/other", "https://plume-call.invalid/print"] {
            for owner in [UUID().uuidString, page.engine.identifier] {
                let folder = try SessionDirectory(upload: owner)
                let handle = unsafe open(folder.url.path(percentEncoded: false), O_DIRECTORY | O_CLOEXEC)
                try #require(handle >= 0)
                defer { close(handle) }
                view.send(ChromiumMessage.print) { message in
                    message["id"] = Int64(7)
                    message["url"] = address
                    message["width"] = 8.27
                    message["height"] = 11.69
                    message.withUnsafeUnderlyingDictionary {
                        unsafe xpc_dictionary_set_fd($0, ChromiumMessage.directory, handle)
                    }
                }
                let source = folder.url.appending(path: "Page.pdf")
                let allowed = address.hasSuffix("print") && owner == page.engine.identifier
                var data: Data?
                for _ in 0..<(allowed ? 250 : 10) where data == nil {
                    try await Task.sleep(for: .milliseconds(40))
                    let written = await PagePrinting.finished(source, file: nil)
                    if let written, PDFDocument(data: written)?.pageCount == 3 { data = written }
                }
                #expect((data != nil) == allowed)
                guard let data else { continue }
                let copy = folder.url.appending(path: "Copy.pdf")
                #expect(await PagePrinting.finished(source, file: copy) == data)
                #expect(try Data(contentsOf: copy) == data)
                #expect(PagePrinting.operation(data) != nil)
                #expect(PagePrinting.operation(Data("%PDF-".utf8)) == nil)
            }
        }
    }

    /// A website's Print button reaches Plume, but a hidden or inactive window never shows a panel.
    @Test func websitePrintButton() async throws {
        let page = try Fixture("print")
        defer { page.close() }
        var requests = 0
        page.engine.status.onPrintRequest = { requests += 1 }
        try await page.wait(for: "Ticket")
        try page.click()
        try await page.wait(for: "Asked 1 function print")
        try await Task.sleep(for: .milliseconds(200))
        #expect(requests == 0)
    }

    /// Chromium still refuses copy protection itself, and Plume hears about it from the page or a frame.
    ///
    /// Clear Key works and stays quiet. The page sees Chromium's own answers under the usual function name.
    @Test(arguments: [
        ("playback", "Refused NotSupportedError requestMediaKeySystemAccess", true),
        ("playback-frame", "Framed Refused NotSupportedError requestMediaKeySystemAccess", true),
        ("playback-open", "Allowed org.w3.clearkey requestMediaKeySystemAccess", false),
    ])
    func protectedPlayback(path: String, answer: String, asks: Bool) async throws {
        let page = try Fixture(path, storage: WebKitStorage(preview: UUID()))
        defer { page.close() }
        let status = page.engine.status
        status.replacePage = { _ in Issue.record("Plume switched engines by itself") }
        try await page.wait(for: answer)
        // An in-memory page has no certificate, so give it the proof a real one would have.
        let address = try #require(AddressInput.destination("https://plume-call.invalid/" + path))
        status.location = .web(address, secure: true)
        for _ in 0..<(asks ? 100 : 10) where status.playback.site == nil {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(status.playback.site == (asks ? "plume-call.invalid" : nil))
    }

    /// Plume’s own list must add to the one from Chromium’s framework, without giving up a check on page requests.
    @Test func keepsFrameworkSwitches() async throws {
        let page = try Fixture("switches")
        defer { page.close() }
        try await page.wait(for: "Off:")
        #expect(page.title == "Off: GlicActorUi LensOverlay OptimizationHints")
    }

    /// The Mac's AutoFill menu inserts text without a key press, even in a password field.
    @Test func insertTextFromAutoFill() async throws {
        let page = try Fixture("login")
        defer { page.close() }
        try await page.wait(for: "Ready")
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        view.send(ChromiumMessage.focus) { $0["value"] = true }
        view.insertText("marsh wren", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await page.wait(for: "Filled 10")
    }

    /// Chromium fills the fields it offered, and nothing for another site.
    @Test func fillsPickedLogin() async throws {
        let storage = WebKitStorage(preview: UUID())
        let page = try Fixture("login", storage: storage)
        defer { page.close() }
        page.engine.status.canAnswer = { true }
        try await page.wait(for: "Ready")
        let vault = try #require(storage.logins)
        #expect(await vault.save("marsh wren", name: "robin", site: "plume-call.invalid"))
        let address = try #require(AddressInput.destination("https://plume-call.invalid/login"))
        page.engine.status.location = .web(address, secure: true)
        let login = page.engine.status.login
        for y in stride(from: 150.0, through: 270, by: 15) where login.field == nil {
            try page.mouse("down", y: y)
            try page.mouse("up", y: y)
            for _ in 0..<10 where login.field == nil { try await Task.sleep(for: .milliseconds(40)) }
        }
        try #require(login.field?.secret == true)
        let fill = try #require(login.fill)
        #expect(await fill("robin", "marsh wren", "https://birds.example") == false)
        #expect(page.title == "Ready")
        login.use(try #require(login.matches.first))
        try await page.wait(for: "Filled robin 10")
    }

    /// Only a password field keeps other apps from reading the keyboard, and only while it has the focus.
    @Test func passwordFieldsAreAnnounced() async throws {
        let page = try Fixture("login")
        defer { page.close() }
        try await page.wait(for: "Ready")
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        view.send(ChromiumMessage.focus) { $0["value"] = true }
        // The page puts the focus in its password field by itself.
        for _ in 0..<50 where !view.typesSecret { try await Task.sleep(for: .milliseconds(40)) }
        #expect(view.typesSecret)
        try page.mouse("down", y: 150)
        try page.mouse("up", y: 150)
        for _ in 0..<50 where view.typesSecret { try await Task.sleep(for: .milliseconds(40)) }
        #expect(!view.typesSecret)
        for y in stride(from: 165.0, through: 270, by: 15) where !view.typesSecret {
            try page.mouse("down", y: y)
            try page.mouse("up", y: y)
            for _ in 0..<10 where !view.typesSecret { try await Task.sleep(for: .milliseconds(40)) }
        }
        #expect(view.typesSecret)
        page.engine.perform(.reload)
        for _ in 0..<50 where view.typesSecret { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!view.typesSecret)
    }

    /// A sign-in frame that leaves the page takes its password field along.
    @Test func removedFramesEndSecureTyping() async throws {
        let page = try Fixture("embedded-login")
        defer { page.close() }
        try await page.wait(for: "Ready")
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        view.send(ChromiumMessage.focus) { $0["value"] = true }
        for _ in 0..<40 where !view.typesSecret { try await Task.sleep(for: .milliseconds(40)) }
        #expect(view.typesSecret)
        try await page.wait(for: "Signed in")
        for _ in 0..<25 where view.typesSecret { try await Task.sleep(for: .milliseconds(40)) }
        #expect(!view.typesSecret)
    }

    /// Both engines must run the same login, passkey, location and pull rules.
    @Test(arguments: ["login-rules", "passkey-rules", "location-rules", "pull-rules"])
    func scriptsMatchWebKit(path: String) async throws {
        let source =
            switch path {
            case "login-rules": LoginFields.rules
            case "passkey-rules": PasskeyBridge.source
            case "pull-rules": PagePull.script
            default: LocationBridge.source
            }
        let page = try Fixture(path)
        defer { page.close() }
        try await page.wait(for: "Rules")
        let rules = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data(rules.utf8)).map { String($0, radix: 16) }.joined(separator: " ")
        #expect(page.title == "Rules " + digest)
    }

    /// A page creates a passkey, checks its signature, and signs in with one picked under a field.
    @Test func passkeyRoundTrip() async throws {
        let storage = WebKitStorage(preview: UUID())
        let page = try Fixture("passkey", storage: storage)
        defer { page.close() }
        page.engine.status.canAnswer = { true }
        try await page.wait(for: "Ready")
        /// Presses a button with the proof of identity that an in-memory page can't have.
        func press(_ y: Double) throws {
            let address = try #require(AddressInput.destination("https://plume-call.invalid/passkey"))
            page.engine.status.location = .web(address, secure: true)
            try page.mouse("down", y: y)
            try page.mouse("up", y: y)
        }
        // Without that proof the page gets nothing.
        try page.click()
        try await page.wait(for: "NotAllowedError")
        #expect(page.engine.status.panels.question == nil)
        func answer(_ value: (PasskeyPrompt) -> String?) async throws {
            let panels = page.engine.status.panels
            for _ in 0..<150 where panels.question == nil { try await Task.sleep(for: .milliseconds(40)) }
            let question = try #require(panels.question, "The page says \(page.title)")
            guard case .passkey(let prompt) = question.kind else { Issue.record("Another question appeared"); return }
            panels.finish(question, value: value(prompt))
        }
        try press(40)
        try await answer { $0 == .create(name: "robin") ? "" : nil }
        try await page.wait(for: "Created")
        let saved = try #require(storage.logins?.passkeys.first)
        #expect(saved.site == "plume-call.invalid" && saved.algorithm == .classic && saved.user == Data([1, 2]))

        let passkeys = page.engine.status.passkeys
        for _ in 0..<50 where passkeys.suggestions.isEmpty { try await Task.sleep(for: .milliseconds(40)) }
        #expect(passkeys.suggestions == [saved])
        await passkeys.use(saved)
        try await page.wait(for: "Picked")

        try press(95)
        try await answer { $0 == .choose([saved]) ? saved.id.base64URL : nil }
        try await page.wait(for: "Verified")

        try press(40)
        try await answer { $0 == .exists ? "" : nil }
        try await page.wait(for: "InvalidStateError")
    }

    /// An ordinary spot offers navigation, and selected text offers a definition and a search.
    @Test func menusForPlainPageAndSelection() throws {
        let page = try Fixture("print")
        defer { page.close() }
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        let plain = page.engine.makeMenu(
            ChromiumMenu(point: .zero, link: nil, selection: "", editable: false), in: view)
        #expect(plain.items.map(\.title) == ["Back", "Forward", "Reload"])
        #expect(plain.items.map(\.isEnabled) == [false, false, true])
        let text = page.engine.makeMenu(
            ChromiumMenu(point: .zero, link: nil, selection: "night heron", editable: false), in: view)
        // The Mac may ask Apple about the words, which a private page must not cause.
        #expect(text.items.map(\.title) == ["Copy"])
        let ordinary = ChromiumPage(
            storage: WebKitStorage(preview: UUID()), space: UUID(),
            restoration: PageRestoration(address: nil, engine: .chromium))
        let saved = ordinary.makeMenu(
            ChromiumMenu(point: .zero, link: nil, selection: "night heron", editable: false), in: view)
        #expect(saved.items.map(\.title) == ["Look Up “night heron”", "", "Copy"])
        let field = page.engine.makeMenu(
            ChromiumMenu(point: .zero, link: nil, selection: "", editable: true), in: view)
        #expect(field.items.map(\.title) == ["Cut", "Copy", "Paste", "Paste and Match Style", "", "Select All"])
        let word = page.engine.makeMenu(
            ChromiumMenu(
                point: .zero, link: nil, selection: "", editable: true, misspelled: "recieve", guesses: ["receive"]),
            in: view)
        // A private page must not teach the Mac's shared dictionary a word.
        #expect(word.items.prefix(3).map(\.title) == ["receive", "", "Cut"])
        #expect(!field.items[0].isEnabled && !field.items[1].isEnabled && field.items[2].isEnabled)
    }

    /// A closed menu keeps none of the words and links that its items, or those of a submenu, held.
    @Test func closedMenuForgetsItsActions() {
        weak var kept: NSObject?
        let menu = NSMenu()
        let inner = NSMenu()
        autoreleasepool {
            let words = NSObject()
            kept = words
            for owner in [menu, inner] {
                let item = NSMenuItem(title: "Fixture", action: nil, keyEquivalent: "")
                item.representedObject = words
                owner.addItem(item)
            }
            menu.items[0].submenu = inner
        }
        #expect(kept != nil)
        autoreleasepool { ChromiumMenuAction.release(menu) }
        #expect(kept == nil && menu.items.count == 1 && inner.items.count == 1)
    }

    /// A private copy that something replaced after the person chose the file never reaches the website.
    @Test func replacedUploadIsRefused() async throws {
        let folder = URL.temporaryDirectory.appending(path: "Upload " + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = ["marsh.txt", "tide.txt"].map { folder.appending(path: $0) }
        for file in files { try Data("words".utf8).write(to: file) }
        let page = UUID().uuidString
        let copies = try await ChromiumUpload.prepare(
            try #require(ChromiumUpload.capture(files)), page: page, budget: 1024)
        var good = XPCDictionary()
        copies.attach(to: &good)
        #expect(good["accept", as: Bool.self] == nil)
        #expect((good[ChromiumMessage.files] as XPCArray?)?.count == 2)

        let root = try #require(
            try FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)
                .first { $0.lastPathComponent.contains(page) })
        let all = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        let copy = try #require(all.compactMap { $0 as? URL }.first { $0.lastPathComponent == "tide.txt" })
        try FileManager.default.removeItem(at: copy)
        try FileManager.default.createSymbolicLink(at: copy, withDestinationURL: files[0])
        var linked = XPCDictionary()
        copies.attach(to: &linked)
        #expect(linked["accept", as: Bool.self] == false)
        #expect((linked[ChromiumMessage.files] as XPCArray?) == nil)
        try FileManager.default.removeItem(at: copy)
        try Data("other".utf8).write(to: copy)
        var other = XPCDictionary()
        copies.attach(to: &other)
        #expect(other["accept", as: Bool.self] == false)
    }

    /// Copy Image puts the picture under the pointer on the clipboard at its own size, once for each menu.
    ///
    /// The page has one picture in its address and one made by a script. Choosing the item of an old menu
    /// again copies nothing and leaves the clipboard alone.
    @Test(arguments: [(50.0, NSColor.red), (150.0, NSColor.blue)])
    func copiesPicture(y: Double, color: NSColor) async throws {
        let page = try Fixture("picture")
        defer { page.close() }
        let clipboard = NSPasteboard(name: NSPasteboard.Name("Plume.copiesPicture.\(UUID().uuidString)"))
        defer { clipboard.releaseGlobally() }
        clipboard.setString("Earlier", forType: .string)
        page.engine.pasteboard = clipboard
        var titles: [String] = []
        var choice: ChromiumMenuAction?
        page.engine.popUp = { menu, _, _ in
            titles = menu.items.map(\.title)
            choice = menu.items.first { $0.title == "Copy Image" }?.representedObject as? ChromiumMenuAction
        }
        func choose() throws {
            let item = try #require(choice?.item)
            NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        }
        try await page.wait(for: "Pictures")
        try page.mouse("down", y: y, button: 2)
        try page.mouse("up", y: y, button: 2)
        for _ in 0..<100 where choice == nil { try await Task.sleep(for: .milliseconds(40)) }
        try choose()
        for _ in 0..<100 where clipboard.data(forType: .png) == nil { try await Task.sleep(for: .milliseconds(40)) }
        #expect(titles.contains("Copy Image") && !titles.contains("Save Image"))
        let picture = try #require(clipboard.data(forType: .png).flatMap(NSBitmapImageRep.init))
        #expect(clipboard.string(forType: .string) == nil)
        #expect(picture.pixelsWide == 3 && picture.pixelsHigh == 2)
        let pixel = try #require(picture.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB))
        let expected = try #require(color.usingColorSpace(.sRGB))
        #expect(abs(pixel.redComponent - expected.redComponent) < 0.1)
        #expect(abs(pixel.blueComponent - expected.blueComponent) < 0.1)

        clipboard.clearContents()
        clipboard.setString("Later", forType: .string)
        try choose()
        try await Task.sleep(for: .milliseconds(400))
        #expect(clipboard.data(forType: .png) == nil && clipboard.string(forType: .string) == "Later")
    }

    /// Nobody can answer in an inactive window, so a leave warning must not trap the tab.
    @Test func inactiveWindowLeavesUnsentPage() async throws {
        let page = try Fixture("unsent")
        defer { page.close() }
        try await page.wait(for: "Untouched")
        try page.click()
        try await page.wait(for: "Unsent")
        page.engine.perform(.visit(try #require(AddressInput.destination("https://plume-call.invalid/priority"))))
        try await page.wait(for: "Priority")
        #expect(page.engine.status.panels.question == nil)
    }

    /// One image offered by a website as its pointer.
    struct Pointer: Sendable {
        var side: Int64 = 32
        var scale = 1.0
        var x: Int64 = 0
        var y: Int64 = 0
        var missing = 0
        var accepted = false
    }

    /// A website's own pointer must be small, complete and correctly anchored.
    @Test(arguments: [
        Pointer(x: 4, y: 4, accepted: true), Pointer(side: 64, scale: 2, y: 63, accepted: true),
        Pointer(side: 256), Pointer(side: 257, scale: 4), Pointer(x: 32), Pointer(x: -1), Pointer(missing: 128),
        Pointer(scale: 0),
    ])
    func websitePointer(sample: Pointer) {
        var event = XPCDictionary()
        event["width"] = sample.side
        event["height"] = sample.side
        event["scale"] = sample.scale
        event["x"] = sample.x
        event["y"] = sample.y
        let pixels = [UInt8](repeating: 200, count: Int(sample.side * sample.side) * 4 - sample.missing)
        event.withUnsafeUnderlyingDictionary {
            unsafe xpc_dictionary_set_data($0, "pixels", pixels, pixels.count)
        }
        let pointer = ChromiumView.cursor(ChromiumEvent(ChromiumSnapshot(event)))
        #expect((pointer != nil) == sample.accepted)
        guard let pointer else { return }
        let points = Double(sample.side) / sample.scale
        #expect(pointer.image.size == NSSize(width: points, height: points))
        #expect(pointer.hotSpot == NSPoint(x: Double(sample.x) / sample.scale, y: Double(sample.y) / sample.scale))
    }

    /// Follows the engine's events for a script address change, then for a real navigation.
    @Test func addressChangeKeepsDocument() throws {
        let room = try #require(AddressInput.destination("https://calls.example/room"))
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: nil)
        let model = BrowserModel(engine: engine)
        defer { model.close() }
        _ = model.open()
        let status = engine.status
        func send(_ operation: String, _ fill: (inout XPCDictionary) -> Void = { _ in }) {
            var event = XPCDictionary()
            fill(&event)
            engine.receive(operation, ChromiumEvent(ChromiumSnapshot(event)))
        }
        func commit(_ url: String) {
            send(ChromiumMessage.state) {
                $0["url"] = url; $0["secure"] = true
            }
        }
        send("document")
        commit(room.url.absoluteString)
        send(ChromiumMessage.state) { $0["title"] = "Standup" }
        let permissions = SitePanelModel()
        permissions.attach(status)
        status.canAnswer = { true }
        send("media") {
            $0["url"] = room.url.absoluteString
            $0["devices"] = Int64(1)
            $0["id"] = Int64(3)
        }
        let question = try #require(permissions.question)
        let document = status.searchIdentity

        commit("https://calls.example/room/lobby")
        #expect(status.searchIdentity == document)
        #expect(status.decoration.title == "Standup")
        #expect(permissions.question == question)

        // A page restored from history can commit without announcing a navigation first.
        send("document")
        commit("https://calls.example/")
        #expect(status.searchIdentity != document)
        #expect(status.decoration.title == nil)
        #expect(permissions.question == nil)

        let restored = status.searchIdentity
        send("mainNavigation")
        send("document")
        commit("https://calls.example/other")
        #expect(status.searchIdentity != restored)
    }
}

/// A file drag that never touches the shared drag pasteboard.
@MainActor private final class FileDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    let draggingLocation: NSPoint
    let draggingDestinationWindow: NSWindow? = nil
    let draggingSourceOperationMask: NSDragOperation = [.copy, .generic]
    let draggedImageLocation = NSPoint.zero
    let draggedImage: NSImage? = nil
    let draggingSource: Any? = nil
    let draggingSequenceNumber = 1
    let springLoadingHighlight = NSSpringLoadingHighlight.none
    var draggingFormation = NSDraggingFormation.none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1

    init(_ files: [URL], at location: NSPoint) {
        draggingLocation = location
        super.init()
        draggingPasteboard.writeObjects(files as [NSURL])
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}

    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}

    func resetSpringLoading() {}
}
