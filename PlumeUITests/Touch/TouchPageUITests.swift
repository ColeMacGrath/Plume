import CoreGraphics
import Foundation
import Testing
import XCUIAutomation

/// What a finger does on the page itself, and what the page may show above it.
@MainActor @Suite(.serialized, .endsPlume) struct TouchPageUITests {
    /// Says when it loaded, so a test sees that it loaded again.
    private static let clock = "<p id=time></p><script>time.textContent = 'Loaded ' + Date.now()</script>"

    private static func document(_ body: String) -> String {
        """
        <!doctype html><html lang=en><meta name=viewport content="width=device-width"><title>Field notes</title>
        <style>:root{color-scheme:light dark}body{margin:0;font:20px system-ui}</style><body><main>\(body)</main></body></html>
        """
    }

    @Test func `Taps at both sides of the screen reach the website`() async throws {
        let page = Self.document(
            """
            <style>button{position:fixed;top:0;height:100vh;width:24px;border:0;padding:0}</style>
            <p id=answer style="margin:200px 60px">Nothing</p>
            <button style="left:0" aria-label="Left side" onclick="answer.textContent='Left tapped'"></button>
            <button style="right:0" aria-label="Right side" onclick="answer.textContent='Right tapped'"></button>
            """)
        let app = try XCUIApplication.touchPlume(["birds.example"], page: page)
        try #require(app.staticTexts["Nothing"].waitForExistence(timeout: 8))
        // On a closed iPhone Duo the page ends beside the round buttons.
        let view = app.webViews.firstMatch.frame,
            corner = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        corner.withOffset(CGVector(dx: view.minX + 6, dy: view.midY)).tap()
        #expect(app.staticTexts["Left tapped"].waitForExistence(timeout: 5))
        corner.withOffset(CGVector(dx: view.maxX - 6, dy: view.midY)).tap()
        #expect(app.staticTexts["Right tapped"].waitForExistence(timeout: 5))
    }

    /// Waits until one of some fields holds the text that was typed.
    private func holds(_ fields: XCUIElementQuery, _ text: String) -> Bool {
        fields.matching(NSPredicate(format: "value == %@", text)).firstMatch.waitForExistence(timeout: 5)
    }

    private static let article = document(
        """
        <p style='margin:140px 60px'>Every feather has a shaft</p>
        <input aria-label="Notes" style="margin:0 60px;width:200px;font-size:20px">
        """)

    /// Starts a fresh iPad window so a previous key can’t change how the system routes the first shortcut.
    private func launch(_ sites: [String], layout: String, appearance: Appearance, page: String? = nil) throws
        -> XCUIApplication
    {
        guard UIDevice.current.userInterfaceIdiom == .pad else { try Test.cancel("Hardware commands need iPad") }
        let app = XCUIApplication.startTouch(
            sites, page: page, appearance: appearance, options: ["-uitest-layout", layout])
        let control = layout == "mac" ? app.buttons["Hide sidebar"].firstMatch : app.tabsButton
        try #require(control.waitForExistence(timeout: 15))
        return app
    }

    @Test(arguments: ["touch", "mac"], Appearance.allCases)
    func `Command-F opens Find as the first input`(layout: String, appearance: Appearance) throws {
        try find(layout: layout, appearance: appearance, tap: false)
    }

    @Test(arguments: ["touch", "mac"], Appearance.allCases)
    func `Command-F right after a tap opens the search and keeps it`(layout: String, appearance: Appearance) throws {
        try find(layout: layout, appearance: appearance, tap: true)
    }

    private func find(layout: String, appearance: Appearance, tap: Bool) throws {
        let app = try launch(["birds.example"], layout: layout, appearance: appearance, page: Self.article)
        let text = app.staticTexts["Every feather has a shaft"].firstMatch
        try #require(text.waitForExistence(timeout: 15))
        try #require(!app.searchFields.firstMatch.exists)
        if tap { text.tap() }
        app.typeKey("f", modifierFlags: .command)
        try checkSearch(app)
        app.webViews.textFields["Notes"].firstMatch.tap()
        try #require(app.searchFields.firstMatch.waitForNonExistence(timeout: 5))
        app.typeText("quill")
        #expect(holds(app.webViews.textFields, "quill"))
    }

    private func checkSearch(_ app: XCUIApplication) throws {
        let search = app.searchFields.firstMatch
        try #require(search.waitForExistence(timeout: 5))
        Attachment.record(app.screenshot().pngRepresentation, named: "Opening Find.png")
        try #require(search.wait(for: \.isHittable, toEqual: true, timeout: 5))
        // Late focus from WebKit or the closing More card used to dismiss Find here.
        #expect(!search.waitForNonExistence(timeout: 2))
        let window = app.windows.firstMatch.frame
        #expect(window.contains(search.frame))
        app.typeText("shaft")
        #expect(holds(app.searchFields, "shaft"))
        let count = app.staticTexts["find.resultLabel"].firstMatch
        #expect(count.wait(for: \.label, toEqual: "1 of 1", timeout: 5))
        #expect(search.isHittable && window.contains(search.frame))
        Attachment.record(app.screenshot().pngRepresentation, named: "Find.png")
    }

    @Test(arguments: ["touch", "mac"], Appearance.allCases)
    func `Command-W closes just the current tab on the first press`(layout: String, appearance: Appearance) throws {
        let app = try twoTabs(layout: layout, appearance: appearance)
        app.typeKey("w", modifierFlags: .command)
        try #require(address("birds.example", in: app).waitForExistence(timeout: 8))
        if layout == "touch" {
            #expect(app.waitForTabs(1))
        } else {
            #expect(app.buttons["tab-1"].firstMatch.exists && !app.buttons["tab-2"].firstMatch.exists)
        }
    }

    @Test(arguments: ["touch", "mac"], Appearance.allCases)
    func `Command-2 selects the older tab on the first press`(layout: String, appearance: Appearance) throws {
        let app = try twoTabs(layout: layout, appearance: appearance)
        app.typeKey("2", modifierFlags: .command)
        #expect(address("birds.example", in: app).waitForExistence(timeout: 8))
    }

    @Test(arguments: ["touch", "mac"], Appearance.allCases)
    func `Command-L edits the current address on the first press`(layout: String, appearance: Appearance) throws {
        let app = try twoTabs(layout: layout, appearance: appearance)
        app.typeKey("l", modifierFlags: .command)
        #expect(app.textFields["Search or enter address"].firstMatch.waitForExistence(timeout: 5))
    }

    private func address(_ site: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND NOT (identifier BEGINSWITH 'tab-')", site))
            .firstMatch
    }

    private func twoTabs(layout: String, appearance: Appearance) throws -> XCUIApplication {
        let app = try launch(["birds.example", "nests.example"], layout: layout, appearance: appearance)
        try #require(address("nests.example", in: app).waitForExistence(timeout: 10))
        try #require(!address("birds.example", in: app).exists)
        if layout == "touch" {
            try #require(app.waitForTabs(2))
        } else {
            try #require(app.buttons["tab-1"].firstMatch.exists && app.buttons["tab-2"].firstMatch.exists)
        }
        return app
    }

    #if targetEnvironment(simulator)
        // Restoring the hinge starts an animation. The next test must not save an intermediate angle.
        @available(iOS 27.1, *)
        private func withPosture(_ hinge: XCUIHinge, test: () throws -> Void) async throws {
            let angle = hinge.angle, orientation = XCUIDevice.shared.orientation
            let result = Result { try test() }
            hinge.angle = angle
            XCUIDevice.shared.orientation = orientation
            let limit = ContinuousClock.now + .seconds(3)
            while abs(hinge.angle - angle) > 0.01 && ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(abs(hinge.angle - angle) <= 0.01)
            try result.get()
        }
    #endif

    /// SwiftUI gave the keyboard back to the page as soon as the card closed, which closed the search too.
    @Test(arguments: Appearance.allCases)
    func `Find in the More card opens the search after a tap on the page`(appearance: Appearance) async throws {
        #if targetEnvironment(simulator)
            if #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge {
                try await withPosture(hinge) {
                    for open in [false, true] {
                        hinge.angle = open ? .pi : 0
                        // The inner screen is landscape when the closed phone is upright.
                        XCUIDevice.shared.orientation = .portrait
                        let app = try moreFind(appearance: appearance)
                        #expect((app.windowSize.width > app.windowSize.height) == open)
                        app.terminate()
                    }
                }
                return
            }
        #endif
        _ = try moreFind(appearance: appearance)
    }

    private func moreFind(appearance: Appearance) throws -> XCUIApplication {
        let app = try XCUIApplication.touchPlume(["birds.example"], page: Self.article, appearance: appearance)
        let text = app.staticTexts["Every feather has a shaft"].firstMatch
        try #require(text.waitForExistence(timeout: 8))
        text.tap()
        try app.openMore(over: "birds.example")
        app.buttons["Find"].firstMatch.tap()
        try checkSearch(app)
        #if targetEnvironment(simulator)
            if #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge {
                text.tap()
                try #require(app.searchFields.firstMatch.waitForNonExistence(timeout: 5))
                try app.openMore(over: "birds.example")
                app.buttons["Find"].firstMatch.tap()
                try checkField(app)
                let keyboard = app.keyboards.firstMatch
                try #require(keyboard.waitForExistence(timeout: 5))
                keyboard.buttons["Search"].tap()
                #expect(keyboard.waitForNonExistence(timeout: 5))
                try checkField(app)
                Attachment.record(app.screenshot().pngRepresentation, named: "Find without keyboard.png")
                if app.windowSize.width > app.windowSize.height {
                    XCUIDevice.shared.orientation = .landscapeLeft
                    try checkField(app)
                    #expect(app.windowSize.width < app.windowSize.height)
                    XCUIDevice.shared.orientation = .portrait
                    try checkField(app)
                    hinge.angle = 0
                    try checkField(app)
                    #expect(app.windowSize.width < 600)
                    hinge.angle = .pi
                    try checkField(app)
                    #expect(app.windowSize.width > app.windowSize.height)
                }
            }
        #endif
        text.tap()
        try #require(app.searchFields.firstMatch.waitForNonExistence(timeout: 5))
        app.webViews.textFields["Notes"].firstMatch.tap()
        app.typeText("quill")
        #expect(holds(app.webViews.textFields, "quill"))
        return app
    }

    private func checkField(_ app: XCUIApplication) throws {
        let search = app.searchFields.firstMatch
        try #require(search.wait(for: \.isHittable, toEqual: true, timeout: 5))
        #expect(app.windows.firstMatch.frame.contains(search.frame))
        #expect(search.value as? String == "shaft")
    }

    @Test func `A pull at the top loads the page again, scrolling inside it never does`() async throws {
        let page = Self.document(
            """
            <div style="padding:120px 20px 0">\(Self.clock)</div>
            <div id=box style="height:45vh;overflow:auto"><div style="height:300vh">
            <p style="padding-top:60vh">Middle of the list</p></div></div>
            <script>box.scrollTop = 200</script>
            """)
        let app = try XCUIApplication.touchPlume(["birds.example"], page: page)
        let time = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Loaded '")).firstMatch
        try #require(time.waitForExistence(timeout: 8))
        let first = time.label, size = app.windowSize
        // Down inside the list, which stands in its middle.
        app.drag(
            from: CGPoint(x: size.width / 2, y: size.height * 0.4),
            to: CGPoint(x: size.width / 2, y: size.height * 0.5), velocity: .slow)
        #expect(!changes(time, from: first, within: 2), "Scrolling a list loaded the page again")
        // Down from the text above it.
        app.drag(
            from: CGPoint(x: size.width / 2, y: 150), to: CGPoint(x: size.width / 2, y: size.height * 0.75),
            velocity: .slow)
        #expect(changes(time, from: first, within: 8), "A pull didn’t load the page again")
        #expect(app.tabCount == 1)
    }

    /// A button once kept its folded place when a page opened a tab: Tabs was gone or a drop stayed under the address.
    @Test func `A tab that a page opens brings back the whole bar`() async throws {
        let page = Self.document(
            """
            <a target=_blank href="https://upload.example/" style="position:fixed;top:40vh;left:30vw">Open another</a>
            <div style="height:500vh"></div>
            """)
        let app = try XCUIApplication.touchPlume(["upload.example"], page: page, options: ["-uitest-page-trusted"])
        let link = app.links["Open another"].firstMatch, size = app.windowSize
        try #require(link.waitForExistence(timeout: 8))
        try await Task.sleep(for: .seconds(1))

        // Hidden buttons stay in the list of elements, so their places tell whether they came back.
        let names = ["Spaces", "Tabs", "Back", "Forward"], address = app.siteButton("upload.example").frame
        func places() -> [CGRect] { names.map { app.buttons[$0].firstMatch.frame } }
        func settles(_ check: ([CGRect]) -> Bool) async throws -> Bool {
            for _ in 0..<25 {
                if check(places()) { return true }
                try await Task.sleep(for: .milliseconds(200))
            }
            return false
        }
        let open = places()
        for count in 2...5 {
            let isLoaded = try await settles { _ in link.isHittable }
            try #require(isLoaded, "The page didn’t load")
            app.drag(
                from: CGPoint(x: size.width / 2, y: size.height * 0.75),
                to: CGPoint(x: size.width / 2, y: size.height * 0.55), velocity: .slow)
            let isFolded = try await settles { $0.allSatisfy { $0.midY > address.midY + 8 && $0.width < 30 } }
            try #require(isFolded, "The bar didn’t fold")
            link.tap()
            try #require(app.waitForTabs(count))
            let isBack = try await settles { now in
                zip(open, now).allSatisfy { hypot($0.midX - $1.midX, $0.midY - $1.midY) < 3 }
            }
            #expect(isBack, "Page \(count): \(zip(names, places()).map { "\($0) \($1)" }), before \(open)")
            Attachment.record(app.screenshot().pngRepresentation, named: "Bar \(count).png")
        }
    }

    /// Waits for other words in an element.
    private func changes(_ element: XCUIElement, from words: String, within timeout: TimeInterval) -> Bool {
        let end = Date.now + timeout
        while Date.now < end {
            if element.exists, element.label != words { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    @Test func `The keyboard never covers a field at the end of the page`() async throws {
        let page = Self.document(
            """
            <div style="height:70vh"></div>
            <input aria-label="Notes" style="font-size:20px;width:80%;margin:0 20px">
            """)
        let app = try XCUIApplication.touchPlume(["birds.example"], page: page)
        let field = app.textFields["Notes"].firstMatch
        try #require(field.waitForExistence(timeout: 8))
        field.tap()
        let keyboard = app.keyboards.firstMatch
        try #require(keyboard.waitForExistence(timeout: 8))
        field.typeText("Feathers")
        #expect(field.value as? String == "Feathers")
        #expect(field.frame.maxY <= keyboard.frame.minY + 1)
    }

    @Test func `A website’s questions become the card and get the answer`() async throws {
        let page = Self.document(
            """
            <p id=answer style="margin:140px 20px 40px">Nothing</p>
            <button style="font-size:20px;margin:20px" onclick="answer.textContent='Confirmed ' + confirm('Keep the nest?')">
            Ask</button><br>
            <button style="font-size:20px;margin:20px" onclick="answer.textContent='Bird ' + prompt('Which bird?', 'Wren')">
            Name</button>
            """)
        let app = try XCUIApplication.touchPlume(["login.example"], page: page, options: ["-uitest-page-trusted"])
        let ask = app.buttons["Ask"].firstMatch
        try #require(ask.waitForExistence(timeout: 8))
        ask.tap()
        try app.require(app.staticTexts["Keep the nest?"].firstMatch, "The first question")
        // Every question names the site that asks.
        #expect(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'login.example'")).firstMatch.exists)
        try app.auditTouchScreen(bar: ["login.example"])
        try #require(app.buttons["OK"].firstMatch.waitUntilReady())
        app.buttons["OK"].firstMatch.tap()
        #expect(app.staticTexts["Confirmed true"].waitForExistence(timeout: 5))
        #expect(app.staticTexts["Keep the nest?"].firstMatch.waitForNonExistence(timeout: 5))
        // A site can’t keep a person busy with questions. For five seconds the next one is declined without a card.
        app.buttons["Name"].firstMatch.tap()
        #expect(app.staticTexts["Bird null"].waitForExistence(timeout: 3))
        #expect(!app.staticTexts["Which bird?"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Name"].firstMatch.tap()
        try app.require(app.staticTexts["Which bird?"].firstMatch, "The second question")
        try #require(app.buttons["OK"].firstMatch.waitUntilReady())
        app.buttons["OK"].firstMatch.tap()
        #expect(app.staticTexts["Bird Wren"].waitForExistence(timeout: 5))
    }

    @Test func `A swipe from the side goes back and forward`() async throws {
        let app = try XCUIApplication.touchPlume(["birds.example"])
        app.siteButton("birds.example").tap()
        let field = app.textFields["Search or enter address"].firstMatch
        try #require(field.waitForExistence(timeout: 5))
        field.typeText("nests.example\n")
        try #require(app.siteButton("nests.example").waitForExistence(timeout: 8))
        let size = app.windowSize, height = size.height * 0.6
        app.drag(from: CGPoint(x: 1, y: height), to: CGPoint(x: size.width * 0.7, y: height))
        #expect(app.siteButton("birds.example").waitForExistence(timeout: 8))
        app.drag(from: CGPoint(x: size.width - 1, y: height), to: CGPoint(x: size.width * 0.3, y: height))
        #expect(app.siteButton("nests.example").waitForExistence(timeout: 8))
        #expect(app.tabCount == 1)
    }

    @Test func `Split view shows two pages and its handle ends it`() async throws {
        #if targetEnvironment(simulator)
            if #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge {
                try await withPosture(hinge) {
                    for angle in [CGFloat.zero, .pi, .pi / 2] {
                        hinge.angle = angle
                        XCUIDevice.shared.orientation = .portrait
                        try checkDivider(inner: angle != 0, folded: angle == .pi / 2)
                    }
                }
                return
            }
        #endif
        try checkDivider()
    }

    private func checkDivider(inner: Bool? = nil, folded: Bool = false) throws {
        let app = try XCUIApplication.touchPlume(["birds.example", "nests.example"])
        defer { app.terminate() }
        if let inner { try #require((app.windowSize.width > app.windowSize.height) == inner) }
        try app.openMore(over: "nests.example")
        app.buttons["Split view"].firstMatch.tap()
        // A slider for VoiceOver, so its kind isn’t fixed here.
        let divider = app.descendants(matching: .any)["Divider"].firstMatch
        try #require(divider.waitForExistence(timeout: 8))
        // The site that came is the one in use, so it stays.
        try #require(app.siteButton("birds.example").waitForExistence(timeout: 8))
        #expect(app.windows.firstMatch.frame.contains(divider.frame))
        divider.press(forDuration: 1)
        let leave = app.buttons["Leave split view"].firstMatch
        try #require(leave.waitForExistence(timeout: 5))
        let choice = app.buttons["Hide the gap"].firstMatch.exists || app.buttons["Show the gap"].firstMatch.exists
        #expect(choice == !folded)
        Attachment.record(app.screenshot().pngRepresentation, named: folded ? "Folded divider.png" : "Divider.png")
        leave.tap()
        #expect(divider.waitForNonExistence(timeout: 5))
        #expect(app.siteButton("birds.example").waitForExistence(timeout: 5))
        #expect(app.tabCount == 2)
    }

    @Test(arguments: Appearance.allCases)
    func `A file from this device runs scripts only after a person allows it`(appearance: Appearance) async throws {
        let app = try XCUIApplication.touchPlume(appearance: appearance, options: ["-uitest-local-html"])
        let run = app.webViews.firstMatch.buttons["Run example"], ready = app.webViews.firstMatch.buttons["Ready"]
        try #require(run.waitForExistence(timeout: 10))
        run.tap()
        #expect(!ready.waitForExistence(timeout: 2))

        try app.openMore(over: "Example.html")
        app.buttons["Site"].firstMatch.tap()
        let permissions = app.buttons["File permissions"].firstMatch
        try #require(permissions.waitForExistence(timeout: 5))
        #expect(app.buttons["Choose asset folder…"].firstMatch.exists)
        Attachment.record(app.screenshot().pngRepresentation, named: "File card.png")
        // The audit guesses at words without an element and means the file behind the card, whose words VoiceOver reads.
        // The words of Plume’s own are looked up by name here.
        let checks = XCUIAccessibilityAuditType.all.subtracting(.elementDetection)
        try app.auditTouchScreen(bar: ["Example.html"], for: checks)
        permissions.tap()
        let scripts = app.switches["Allow JavaScript"].firstMatch, network = app.switches["Allow internet access"]
        try #require(scripts.waitForExistence(timeout: 5))
        #expect(scripts.value as? String == "0" && network.firstMatch.value as? String == "0")
        // A review stays in the glass card. It neither opens a sheet nor exposes the file beneath it.
        #expect(app.sheets.count == 0)
        #expect(run.waitForNonExistence(timeout: 5))
        #expect(app.buttons["Choose project folder…"].firstMatch.exists)
        scripts.switches.firstMatch.tap()
        app.buttons["Cancel"].firstMatch.tap()
        try #require(scripts.waitForNonExistence(timeout: 5))
        try #require(run.waitForExistence(timeout: 5))
        try app.openMore(over: "Example.html")
        app.buttons["Site"].firstMatch.tap()
        try #require(permissions.waitForExistence(timeout: 5))
        permissions.tap()
        try #require(scripts.waitForExistence(timeout: 5))
        #expect(scripts.value as? String == "0" && network.firstMatch.value as? String == "0")
        // Nothing here can take a remembered choice back.
        #expect(!app.buttons["Remember File"].exists)
        scripts.switches.firstMatch.tap()
        #expect(app.staticTexts["WebGL, WebAssembly and calls stay off in local files."].waitForExistence(timeout: 3))
        Attachment.record(app.screenshot().pngRepresentation, named: "File permissions.png")
        try app.auditTouchScreen(bar: ["Example.html"], for: checks)
        let once = app.buttons["Allow Once"].firstMatch
        try #require(once.waitUntilReady())
        once.tap()
        #expect(scripts.waitForNonExistence(timeout: 5))
        try #require(run.waitForExistence(timeout: 8))
        run.tap()
        #expect(ready.waitForExistence(timeout: 5))
    }
}
