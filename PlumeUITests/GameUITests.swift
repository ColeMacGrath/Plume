import CoreGraphics
import Testing
import XCUIAutomation

/// Opens the feather game in every way that the Mac offers, with offline pages only.
@MainActor struct GameUITests {
    /// The window of the game, whatever else is open.
    private func game(in app: XCUIApplication) -> XCUIElement {
        app.windows.containing(.any, identifier: "playGame").firstMatch
    }

    /// Types into a field and presses Return.
    private func submit(_ text: String, in field: XCUIElement) throws {
        field.enter(text)
        try #require((field.value as? String)?.lowercased() == text.lowercased())
        field.typeKey(.return, modifierFlags: [])
    }

    @Test(arguments: Appearance.allCases)
    func `A page that can’t load offers the game`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-page-failure", "-uitest-offline"]
        app.launch()
        defer { app.terminate() }
        let play = app.buttons["recoveryPlay"]
        try #require(play.waitForExistence(timeout: 8))
        play.click()
        let start = app.buttons["playGame"]
        try #require(start.waitForExistence(timeout: 8))
        let window = game(in: app)
        // The canvas needs a moment for its first picture.
        #expect(start.wait(for: \.isHittable, toEqual: true, timeout: 5))
        Attachment.record(window.screenshot().image, named: "Game waiting, \(appearance)")
        app.separateWindowsForAudit()
        try app.performAccessibilityAuditAtAnyScale()
        // A click works whether a saved game waits or not. Start over makes both the same.
        if app.buttons["Start over"].exists { app.buttons["Start over"].click() } else { start.click() }
        let pause = app.buttons["Pause"].firstMatch
        try #require(pause.waitForExistence(timeout: 5))
        #expect(start.waitForNonExistence(timeout: 3))
        // VoiceOver meets the path as a slider with two lanes.
        #expect(app.sliders["Feather game"].exists)
        app.typeKey(.rightArrow, modifierFlags: [])
        Attachment.record(app.windows["Feather game"].screenshot().image, named: "Game playing, \(appearance)")
        app.typeKey(.escape, modifierFlags: [])
        #expect(app.staticTexts["Paused"].waitForExistence(timeout: 5))
        #expect(app.buttons["Close game"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        #expect(start.waitForNonExistence(timeout: 5))
        // The page behind it is untouched, and the game waits where it stopped.
        try #require(play.exists)
        play.click()
        #expect(app.buttons["Start over"].waitForExistence(timeout: 8))
        app.typeKey(.escape, modifierFlags: [])
        #expect(start.waitForNonExistence(timeout: 5))
        app.typeKey(.return, modifierFlags: [])
        #expect(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
    }

    @Test func `The word opens the game from every field and never a page`() throws {
        let app = XCUIApplication.freshPlume(in: .light, article: false)
        app.launch()
        defer { app.terminate() }
        let start = app.textFields["startSearch"]
        try #require(start.waitForExistence(timeout: 8))
        app.typeKey("l", modifierFlags: .command)
        try submit("plume:play", in: start)
        let play = app.buttons["playGame"]
        #expect(play.waitForExistence(timeout: 8))
        app.typeKey("w", modifierFlags: .command)
        #expect(play.waitForNonExistence(timeout: 5))
        app.typeKey("t", modifierFlags: .command)
        let command = app.textFields["commandSearch"]
        try #require(command.waitForExistence(timeout: 5))
        try submit("plume:play", in: command)
        #expect(play.waitForExistence(timeout: 8))
        #expect(command.waitForNonExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        #expect(play.waitForNonExistence(timeout: 5))
        // No page was requested, so the start page is still there.
        #expect(start.waitForExistence(timeout: 5))
        #expect(!app.webViews.firstMatch.exists)
    }

    @Test func `A private window never shows the saved game`() throws {
        let app = XCUIApplication.freshPlume(in: .light, article: false)
        app.launch()
        defer { app.terminate() }
        let start = app.textFields["startSearch"]
        try #require(start.waitForExistence(timeout: 8))
        // A saved game waits first.
        app.typeKey("l", modifierFlags: .command)
        try submit("plume:play", in: start)
        let play = app.buttons["playGame"]
        try #require(play.waitForExistence(timeout: 8))
        play.click()
        try #require(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        try #require(app.buttons["Start over"].waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        try #require(play.waitForNonExistence(timeout: 5))
        app.typeKey("n", modifierFlags: [.command, .shift])
        let window = app.windows.containing(.any, identifier: "privateWindow").firstMatch
        let field = window.textFields["startSearch"]
        try #require(field.waitForExistence(timeout: 8))
        app.typeKey("l", modifierFlags: .command)
        try submit("plume:play", in: field)
        try #require(play.waitForExistence(timeout: 8))
        #expect(!app.buttons["Start over"].exists)
        #expect(app.staticTexts["Ink is coming"].exists)
    }

    @Test func `Five clicks on the feather in Settings open the game`() throws {
        let app = XCUIApplication.freshPlume(in: .light)
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.waitForExistence(timeout: 10))
        app.typeKey(",", modifierFlags: .command)
        let window = app.windows["com_apple_SwiftUI_Settings_window"]
        try #require(window.waitForExistence(timeout: 5))
        let name = window.staticTexts["Plume"].firstMatch
        try #require(name.waitForExistence(timeout: 5))
        let edge = window.frame.maxX - name.frame.minX
        let feather = name.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: edge - 190, dy: 0))
        for _ in 0..<4 { feather.click() }
        #expect(!app.buttons["playGame"].waitForExistence(timeout: 1))
        feather.click()
        #expect(app.buttons["playGame"].waitForExistence(timeout: 8))
    }
}
