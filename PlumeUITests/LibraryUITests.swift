import AppKit
import Testing
import XCUIAutomation

/// Exercises the ordinary history warning with a deliberately unavailable store.
@MainActor struct LibraryUITests {
    @Test(arguments: Appearance.allCases)
    func `A failed history save keeps the page and keyboard available`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-history-failure")
        app.launch()
        defer { app.terminate() }
        let heading = app.webViews.firstMatch.staticTexts["Flight feathers"]
        try #require(heading.waitForExistence(timeout: 8))
        try #require(app.staticTexts["Some visits couldn’t be saved to history."].waitForExistence(timeout: 5))
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        let shot = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(shot))
        Attachment.record(shot.image, named: "History, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }
}
