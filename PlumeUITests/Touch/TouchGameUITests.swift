import CoreGraphics
import Foundation
import Testing
import XCUIAutomation

/// Opens the feather game in the ways that iPhone and iPad offer, with offline pages only.
@MainActor @Suite(.serialized, .endsPlume) struct TouchGameUITests {
    /// Opens the search card and sends the hidden word.
    private func type(_ text: String, in app: XCUIApplication, over button: XCUIElement) throws {
        button.tap()
        let field = app.textFields["Search or enter address"].firstMatch
        try #require(field.waitForExistence(timeout: 5))
        field.typeText(text + "\n")
    }

    /// Plays for a moment and stops, so that a game waits.
    private func playAndPause(_ app: XCUIApplication) throws {
        let again = app.buttons["Start over"].firstMatch, play = app.buttons["playGame"].firstMatch
        try #require(play.waitForExistence(timeout: 10))
        if again.exists { again.tap() } else { play.tap() }
        let pause = app.buttons["Pause"].firstMatch
        try #require(pause.waitForExistence(timeout: 5))
        try #require(app.sliders["Feather game"].firstMatch.waitForExistence(timeout: 3))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.7)).tap()
        Attachment.record(app.screenshot().pngRepresentation, named: "Game playing.png")
        pause.tap()
        try #require(again.waitForExistence(timeout: 5))
        #expect(!app.sliders["Feather game"].firstMatch.exists)
    }

    @Test(arguments: Appearance.allCases)
    func `The word opens the game, which waits for the next time`(appearance: Appearance) async throws {
        let app = try XCUIApplication.touchPlume(["birds.example"], appearance: appearance)
        try type("plume:play", in: app, over: app.siteButton("birds.example"))
        try playAndPause(app)
        Attachment.record(app.screenshot().pngRepresentation, named: "Game paused \(appearance).png")
        try app.auditTouchScreen(for: [.hitRegion, .sufficientElementDescription, .trait, .textClipped, .contrast])
        let leave = app.buttons["Close game"].firstMatch
        try #require(leave.wait(for: \.isHittable, toEqual: true, timeout: 5))
        leave.tap()
        // The page is still the one from before.
        try #require(app.siteButton("birds.example").waitForExistence(timeout: 5))
        #expect(app.tabCount == 1)
        try type("Plume:play", in: app, over: app.siteButton("birds.example"))
        #expect(app.buttons["Start over"].firstMatch.waitForExistence(timeout: 10))
        // Private browsing doesn’t know about it.
        app.buttons["closeGame"].firstMatch.tap()
        try app.choose("Private", from: app.buttons["Spaces"].firstMatch)
        let search = app.siteButton("Search")
        try #require(search.waitForExistence(timeout: 8))
        try type("plume:play", in: app, over: search)
        try #require(app.buttons["playGame"].firstMatch.waitForExistence(timeout: 10))
        #expect(!app.buttons["Start over"].firstMatch.exists)
    }

    @Test func `A lost round can close without starting another one`() throws {
        let app = try XCUIApplication.touchPlume(["birds.example"], options: ["-uitest-autoplay", "900"])
        let page = app.siteButton("birds.example")
        try type("plume:play", in: app, over: page)
        try #require(app.staticTexts["Out of feathers"].firstMatch.waitForExistence(timeout: 30))
        #expect(app.buttons["playGame"].firstMatch.label == "Try again")
        let leave = app.buttons["Close game"].firstMatch
        try #require(leave.wait(for: \.isHittable, toEqual: true, timeout: 5))
        leave.tap()
        #expect(page.waitForExistence(timeout: 5))
        #expect(app.tabCount == 1)
    }

    @Test func `Five taps on the version open the game`() async throws {
        let app = XCUIApplication.startTouch(["birds.example"], options: ["-uitest-sheet", "settings"])
        // The row speaks as one element, with its value behind the name.
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Version'")).firstMatch
        try #require(app.buttons["Done"].firstMatch.waitForExistence(timeout: 15))
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        try #require(row.isHittable)
        let place = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), version = row.label
        for _ in 0..<2 { place.tap() }
        #expect(row.label == version)
        // Waiting starts over, so each round below begins at the first tap.
        try await Task.sleep(for: .seconds(2.5))
        for _ in 0..<3 { place.tap() }
        #expect(row.label.contains("2 more…"))
        try await Task.sleep(for: .seconds(2.5))
        #expect(row.label == version)
        #expect(!app.buttons["playGame"].firstMatch.exists)
        for _ in 0..<5 { place.tap() }
        try #require(app.buttons["playGame"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["closeGame"].firstMatch.tap()
        #expect(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
    }
}
