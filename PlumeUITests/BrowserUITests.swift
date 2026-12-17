import AppKit
import Testing
import XCUIAutomation

/// Verifies that a local document reaches the window and closes from the keyboard.
@MainActor struct BrowserUITests {
    @Test(arguments: Appearance.allCases)
    func `A saved page is readable and closes with the window`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        let window = app.windows.firstMatch
        let page = window.webViews.firstMatch
        try #require(page.waitForExistence(timeout: 8))
        try #require(page.staticTexts["Flight feathers"].waitForExistence(timeout: 5))
        let picture = window.screenshot()
        Attachment.record(picture.image, named: "Page, \(appearance)")
        #expect(appearance.matches(picture))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("w", modifierFlags: .command)
        #expect(window.waitForNonExistence(timeout: 5))
    }
}
