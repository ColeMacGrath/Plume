import CoreGraphics
import Foundation
import Testing
import XCUIAutomation

/// What Plume explains above the address: a device that the system withholds, and a connection that isn’t secure.
///
/// Every page is made up, and the refusals come from the test. No camera, microphone or location is ever used.
@MainActor @Suite(.serialized, .endsPlume) struct TouchNoticeUITests {
    nonisolated private static let styles = ["touch", "mac"]
    // The bar and the sidebar keep their size on purpose. The sidebar’s own audit allows it too.
    private static let fixed = ["login.example", "192.168.0.1", "Not secure", "Nest call", "New tab"]
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let page = """
        <!doctype html><html lang=en><meta name=viewport content="width=device-width"><title>Nest call</title>
        <style>:root{color-scheme:light dark}body{margin:0;padding:70px 90px 0;font:20px system-ui}
        button{display:block;font:20px system-ui;margin:0 0 16px;padding:12px}</style><body><main>
        <button onclick="ask({audio:true})">Use microphone</button>
        <button onclick="ask({video:true})">Use camera</button>
        <button onclick="navigator.geolocation.getCurrentPosition(()=>say('Found'),()=>say('Refused'))">Use location</button>
        <p id=answer>Ready</p></main>
        <script>let count = 0
        const say = (word) => answer.textContent = word + ' ' + ++count
        const ask = (what) => navigator.mediaDevices.getUserMedia(what).then(() => say('Started'), () => say('Refused'))
        </script></body></html>
        """

    /// Opens a site that may ask for devices, which the system withholds.
    ///
    /// - Parameters:
    ///   - device: The blocked device.
    ///   - style: The layout. Only a wide iPad window has the Mac’s.
    ///   - appearance: Light or dark.
    ///   - options: More launch arguments.
    /// - Returns: The running app, with the page on screen.
    /// - Throws: A failed requirement without the page, or a cancellation on a device without room for a sidebar.
    private func open(
        _ device: String, style: String = "touch", appearance: Appearance = .light, options: [String] = []
    ) throws -> XCUIApplication {
        let app = XCUIApplication.startTouch(
            ["login.example"], page: Self.page, appearance: appearance,
            options: ["-uitest-page-trusted", "-uitest-blocked", device, "-uitest-layout", style] + options)
        try #require(app.buttons["Use \(device)"].firstMatch.waitForExistence(timeout: 20))
        try skipWithoutSidebar(app, style: style)
        // A site may ask only once its whole page is there.
        if style == "touch" {
            try #require(app.siteButton("login.example").waitForExistence(timeout: 10))
        } else {
            // The button says Stop until then. A test can run in Spanish.
            let reload = NSPredicate(format: "label IN %@", ["Reload", "Recargar"])
            try #require(app.buttons.matching(reload).firstMatch.waitForExistence(timeout: 10))
        }
        return app
    }

    private func skipWithoutSidebar(_ app: XCUIApplication, style: String) throws {
        // By its identity or count, because a test can run in Spanish.
        guard style == "mac", !app.buttons["spaceMenu"].firstMatch.waitForExistence(timeout: 5) else { return }
        try Test.cancel("Only a wide iPad window has the Mac’s sidebar")
    }

    /// Taps the site’s button and allows it in Plume’s own question.
    private func ask(_ device: String, _ app: XCUIApplication) throws {
        app.buttons["Use \(device)"].firstMatch.tap()
        try allow(device, app)
    }

    /// Location asks for how long in a menu.
    private func allow(_ device: String, _ app: XCUIApplication) throws {
        let allow = device == "location" ? app.buttons["locationDuration"].firstMatch : app.buttons["Allow"].firstMatch
        try app.require(allow, "The question about the \(device)")
        try #require(allow.waitUntilReady())
        allow.tap()
        guard device == "location" else { return }
        let once = app.buttons["Allow This Time Only"].firstMatch
        try app.require(once, "The menu for the location")
        once.tap()
    }

    private func answer(_ number: Int, _ app: XCUIApplication) -> Bool {
        app.staticTexts["Refused \(number)"].firstMatch.waitForExistence(timeout: 8)
    }

    private func words(_ start: String, _ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    @Test(
        arguments: [
            ("microphone", "The microphone is off"), ("camera", "The camera is off"), ("location", "Location is off"),
        ], styles)
    func `Each blocked device is explained above the address`(
        device: (name: String, words: String), style: String
    ) async throws {
        let app = try open(device.name, style: style, options: ["-uitest-notice-stays", "YES"])
        let words = words(device.words, app)
        #expect(!words.exists)
        try ask(device.name, app)
        try app.require(words, "The notice about the \(device.name)")
        #expect(answer(1, app))
        Attachment.record(app.screenshot().pngRepresentation, named: "\(device.name), \(style).png")
        let settings = app.buttons["Open Settings"].firstMatch, close = app.buttons["Dismiss"].firstMatch
        #expect(settings.isHittable && close.isHittable)
        let window = app.windows.firstMatch.frame
        for element in [words, settings, close] { #expect(window.contains(element.frame)) }
        if style == "touch" { #expect(settings.frame.maxY < app.siteButton("login.example").frame.minY) }
        #expect(min(close.frame.width, close.frame.height) >= 44)
        close.tap()
        #expect(words.waitForNonExistence(timeout: 5))
        // Closed by hand, it stays closed. A site can’t put it back over its own page.
        app.buttons["Use \(device.name)"].firstMatch.tap()
        // Allowed for one time only, so the site has to ask again.
        if device.name == "location" { try allow(device.name, app) }
        #expect(answer(2, app))
        #expect(!words.waitForExistence(timeout: 2))
    }

    @Test func `The notice leaves by itself and returns when the site asks again`() async throws {
        let app = try open("microphone"), words = words("The microphone is off", app)
        try ask("microphone", app)
        try app.require(words, "The notice")
        #expect(words.waitForNonExistence(timeout: 20))
        app.buttons["Use microphone"].firstMatch.tap()
        #expect(words.waitForExistence(timeout: 8))
    }

    @Test func `An open strip or card comes first, and the notice returns after it`() async throws {
        let app = try open("microphone", options: ["-uitest-notice-stays", "YES"])
        let words = words("The microphone is off", app)
        try ask("microphone", app)
        try app.require(words, "The notice")
        try app.openMore(over: "login.example")
        #expect(words.waitForNonExistence(timeout: 5))
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        #expect(words.waitForExistence(timeout: 8))
    }

    #if targetEnvironment(simulator)
        /// Looks at the Settings app without changing anything in it.
        @Test func `Open Settings leads to the system’s settings`() async throws {
            let app = try open("camera", options: ["-uitest-notice-stays", "YES"])
            try ask("camera", app)
            let button = app.buttons["Open Settings"].firstMatch
            try app.require(button, "The way to Settings")
            button.tap()
            let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
            #expect(settings.wait(for: .runningForeground, timeout: 15))
            settings.terminate()
        }
    #endif

    @Test(arguments: styles, Appearance.allCases)
    func `The notice passes the accessibility audit`(style: String, appearance: Appearance) async throws {
        let app = try open("camera", style: style, appearance: appearance, options: ["-uitest-notice-stays", "YES"])
        try ask("camera", app)
        try app.require(words("The camera is off", app), "The notice")
        #expect(answer(1, app))
        Attachment.record(app.screenshot().pngRepresentation, named: "Audit, \(style), \(appearance).png")
        var unsure: Set<TextSample> = []
        try app.auditTouchScreen(bar: Self.fixed) { unsure.insert($0) }
        // While the audit makes all text larger, the words can start to scroll, and it loses them. Colors don’t change
        // the size of text, so one appearance answers for both.
        guard appearance == .light, !unsure.isEmpty else { return }
        let large = try open("camera", style: style, options: Self.largest + ["-uitest-notice-stays", "YES"])
        try ask("camera", large)
        try large.require(words("The camera is off", large), "The notice with the largest text")
        for sample in unsure where !Self.fixed.contains(sample.label) {
            let same = large.otherElements["pageNotice"].descendants(matching: sample.type).named(sample.label)
            #expect(same.exists && same.frame.height > sample.height * 1.3, "\(sample.label) doesn’t grow")
        }
    }

    /// Spanish has the longest words of both languages.
    @Test(arguments: styles) func `The largest text still fits and can be closed`(style: String) async throws {
        let app = try open(
            "microphone", style: style,
            options: Self.largest + ["-uitest-notice-stays", "YES", "-AppleLanguages", "(es)"])
        app.buttons["Use microphone"].firstMatch.tap()
        let allow = app.buttons["Permitir"].firstMatch
        try app.require(allow, "The question")
        try #require(allow.waitUntilReady())
        allow.tap()
        let notice = app.otherElements["pageNotice"].firstMatch
        try app.require(notice, "The notice")
        try await Task.sleep(for: .seconds(1))
        Attachment.record(app.screenshot().pngRepresentation, named: "Largest text, \(style).png")
        let window = app.windows.firstMatch.frame
        #expect(window.contains(notice.frame))
        let close = app.buttons["Descartar"].firstMatch
        #expect(close.isHittable)
        // In a small window the words scroll, so the button can wait below them.
        let settings = app.buttons["Abrir Configuración"].firstMatch
        for _ in 0..<4 where !settings.isHittable { notice.swipeUp(velocity: .slow) }
        #expect(settings.isHittable)
        close.tap()
        #expect(notice.waitForNonExistence(timeout: 5))
    }

    /// Types an address of the person’s own network, like a router’s, and answers Plume’s question about it.
    private func visitRouter(
        _ choice: String, style: String, appearance: Appearance = .light
    ) throws -> XCUIApplication {
        let app = XCUIApplication.startTouch(
            page: Self.page, appearance: appearance,
            options: ["-uitest-layout", style, "-uitest-notice-stays", "YES"])
        if style == "touch" {
            try #require(app.siteButton("Search").waitForExistence(timeout: 20))
            app.siteButton("Search").tap()
        } else {
            try #require(app.buttons["spaceMenu"].firstMatch.exists || app.tabsButton.waitForExistence(timeout: 20))
            try skipWithoutSidebar(app, style: style)
            app.typeKey("l", modifierFlags: .command)
        }
        let field = app.textFields["Search or enter address"].firstMatch
        try app.require(field, "The field for the address")
        field.typeText("http://192.168.0.1\n")
        let button = app.buttons[choice].firstMatch
        try app.require(button, "The question about HTTP")
        try #require(button.waitUntilReady())
        button.tap()
        return app
    }

    private func saysNotSecure(_ app: XCUIApplication, style: String) -> Bool {
        if style == "touch" {
            // The address is there first. Its lock follows once the page arrives.
            return app.buttons.matching(
                NSPredicate(format: "label == '192.168.0.1' AND value == 'Not secure'")
            ).firstMatch.waitForExistence(timeout: 10)
        }
        let address = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Not secure' AND label CONTAINS '192.168.0.1'"))
        return address.firstMatch.waitForExistence(timeout: 10)
    }

    @Test(arguments: styles, Appearance.allCases)
    func `An allowed HTTP address is named above the address and beside it`(
        style: String, appearance: Appearance
    ) async throws {
        let app = try visitRouter("allowHTTPInSpace", style: style, appearance: appearance)
        let add = app.buttons["Add Exception"].firstMatch
        try app.require(add, "The second question")
        add.tap()
        let words = words("Unencrypted HTTP connection to 192.168.0.1:80", app)
        try app.require(words, "The notice about HTTP")
        #expect(saysNotSecure(app, style: style))
        #expect(!app.buttons["Open Settings"].exists)
        Attachment.record(app.screenshot().pngRepresentation, named: "HTTP, \(style), \(appearance).png")
        try app.auditTouchScreen(bar: Self.fixed)
        app.buttons["Dismiss"].firstMatch.tap()
        #expect(words.waitForNonExistence(timeout: 5))
    }

    /// The person just read the warning, so the address alone keeps saying it.
    @Test(arguments: styles) func `A single HTTP visit is marked beside the address only`(style: String) async throws {
        let app = try visitRouter("visitHTTPOnce", style: style)
        #expect(saysNotSecure(app, style: style))
        #expect(!app.otherElements["pageNotice"].exists)
    }

    @Test func `A secure site shows neither the notice nor the warning`() async throws {
        let app = try XCUIApplication.touchPlume(
            ["login.example"], page: Self.page, options: ["-uitest-page-trusted"])
        #expect(!app.otherElements["pageNotice"].waitForExistence(timeout: 3))
        #expect(app.siteButton("login.example").value as? String != "Not secure")
    }
}
