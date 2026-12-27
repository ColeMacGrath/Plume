import CoreGraphics
import Testing
import XCUIAutomation

/// The full screens, private browsing, and the style of the Mac on iPad.
@MainActor @Suite(.serialized, .endsPlume) struct TouchScreensUITests {
    nonisolated private static let screens = ["downloads", "history", "bookmarks", "archive", "spaces", "settings"]
    /// Headers and footers of lists. iOS draws them in its own gray, about 3.3:1, in every app.
    private static let gray: Set<String> = [
        "Search", "Privacy", "Layout", "Closed, it fills the whole line.",
        "Each space has separate tabs, logins and history.",
        "Sends what you type in the address field to Google, and only when Google is the default. Never in private browsing.",
        "Links without a rule open in a new tab in the current space.",
        "Applies to all ordinary spaces. Restore tabs from More → History → Archive.",
    ]
    /// The largest size a person can choose in the system’s settings.
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    @Test(arguments: screens) func `Every screen passes the accessibility audit`(screen: String) async throws {
        let app = try await open(screen, options: [])
        var unsure: [String: CGFloat] = [:]
        try app.auditTouchScreen(known: Self.gray) { unsure[$0] = $1.height }
        // The rest of a long list. Text size and clipping were asked above and below.
        for _ in 0..<2 where screen == "settings" {
            app.swipeUp()
            try app.auditTouchScreen(for: [.contrast, .hitRegion, .sufficientElementDescription], known: Self.gray)
        }
        app.buttons["Done"].firstMatch.tap()
        #expect(app.tabsButton.waitForExistence(timeout: 5))
        guard !unsure.isEmpty else { return }
        let large = try await open(screen, options: Self.largest)
        for step in 0..<14 where !unsure.isEmpty {
            if step > 0 { large.swipeUp(velocity: .slow) }
            // The bar behind the screen can have the same word, so every element of that name counts.
            unsure = unsure.filter { name, height in
                let texts = large.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name))
                return !texts.allElementsBoundByIndex.contains { $0.frame.height > height * 1.3 }
            }
        }
        #expect(unsure.isEmpty, "These don’t grow with the text size: \(unsure.keys.sorted())")
    }

    @Test(arguments: screens) func `Every screen can still be read and closed with the largest text`(
        screen: String
    ) async throws {
        let app = try await open(screen, options: Self.largest)
        let done = app.buttons["Done"].firstMatch
        #expect(done.isHittable)
        #expect(app.windows.firstMatch.frame.contains(done.frame))
        try app.auditTouchScreen(
            for: [.contrast, .hitRegion, .sufficientElementDescription, .trait, .textClipped], known: Self.gray)
        done.tap()
        #expect(done.waitForNonExistence(timeout: 5))
    }

    /// Every address shows Plume’s own article here, so the test never contacts the website.
    @Test(arguments: [("en", ["Privacy Policy", "Support"]), ("es", ["Política de privacidad", "Ayuda"])])
    func `Settings opens the policy and support in a tab`(language: String, titles: [String]) async throws {
        let app = XCUIApplication.startTouch(
            ["birds.example"], options: ["-uitest-sheet", "settings", "-AppleLanguages", "(\(language))"])
        let policy = app.links["website-privacy"].firstMatch, help = app.links["website-support"].firstMatch
        for _ in 0..<8 where !help.isHittable { app.swipeUp() }
        try #require(policy.isHittable && help.isHittable)
        #expect([policy.label, help.label] == titles)
        #expect(min(policy.frame.height, help.frame.height) >= 44)
        Attachment.record(app.screenshot().pngRepresentation, named: "Settings links \(language).png")
        policy.tap()
        #expect(app.siteButton("colemacgrath.github.io").waitForExistence(timeout: 10))
        #expect(!policy.exists)
        Attachment.record(app.screenshot().pngRepresentation, named: "Policy tab \(language).png")
    }

    /// Starts Plume with one screen open.
    private func open(_ screen: String, options: [String]) async throws -> XCUIApplication {
        // The bar lies behind the screen, so only the screen’s own button counts here.
        let app = XCUIApplication.startTouch(options: ["-uitest-sheet", screen] + options)
        try #require(app.buttons["Done"].firstMatch.waitForExistence(timeout: 15))
        return app
    }

    @Test func `Private browsing ends with its last tab and never comes back`() async throws {
        let app = try XCUIApplication.touchPlume(["birds.example"])
        try app.choose("Private", from: app.buttons["Spaces"].firstMatch)
        let spaces = app.buttons.matching(NSPredicate(format: "label == 'Spaces' AND value == 'Private'")).firstMatch
        try #require(spaces.waitForExistence(timeout: 8))
        app.siteButton("Search").tap()
        let field = app.textFields["Search or enter address"].firstMatch
        try #require(field.waitForExistence(timeout: 5))
        field.typeText("nests.example\n")
        try #require(app.siteButton("nests.example").waitForExistence(timeout: 8))
        // Nothing here may keep the page.
        try app.openMore(over: "nests.example")
        #expect(app.buttons["Close private tabs"].firstMatch.exists)
        for title in ["Pin", "Add bookmark", "History", "Bookmarks"] {
            #expect(!app.buttons[title].firstMatch.exists, "Private browsing offers \(title)")
        }
        app.buttons["Close private tabs"].firstMatch.tap()
        #expect(spaces.waitForNonExistence(timeout: 8))
        #expect(app.siteButton("birds.example").waitForExistence(timeout: 8))
        // A new private session starts empty.
        try app.choose("Private", from: app.buttons["Spaces"].firstMatch)
        try #require(spaces.waitForExistence(timeout: 8))
        #expect(app.siteButton("Search").waitForExistence(timeout: 5))
        #expect(app.tabCount == 1)
    }

    @Test func `The Mac’s style needs a window with room for a sidebar`() async throws {
        let app = try XCUIApplication.touchPlume(["birds.example", "nests.example"])
        try app.openMore(over: "nests.example")
        let layout = app.buttons["Layout"].firstMatch, mac = app.buttons["Mac"].firstMatch
        guard layout.exists else {
            #expect(app.windowSize.width < 744 && !mac.exists)
            return
        }
        layout.tap()
        // An iPhone Duo offers the side of its address instead, however wide it is.
        if app.staticTexts["Address when open"].firstMatch.waitForExistence(timeout: 3) {
            #expect(!mac.exists)
            return
        }
        try #require(mac.waitForExistence(timeout: 5))
        mac.tap()
        let hide = app.buttons["Hide sidebar"].firstMatch
        try #require(hide.waitForExistence(timeout: 8))
        #expect(!app.tabsButton.exists)
        // The address and the title above it stay on one line. Their second line and the space use the system’s gray.
        try app.auditTouchScreen(bar: ["nests.example", "Flight feathers"], known: ["nests.example", "Personal"])
        // Holding a tab offers to close them all, with the same question as everywhere.
        let row = app.buttons["Birds"].firstMatch
        try #require(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1)
        let all = app.buttons["Close all tabs"].firstMatch
        try #require(all.waitForExistence(timeout: 5))
        all.tap()
        let question = app.alerts["Close all tabs?"]
        try #require(question.waitForExistence(timeout: 5))
        question.buttons["Cancel"].tap()
        hide.tap()
        let show = app.buttons["Show sidebar"].firstMatch
        #expect(show.waitForExistence(timeout: 5))
        show.tap()
        #expect(hide.waitForExistence(timeout: 5))
    }
}
