import Testing
import XCUIAutomation

/// Opens extension controls in an isolated browser with no provider access.
@MainActor struct ExtensionsUITests {
    @Test(arguments: Appearance.allCases)
    func `Temporary browsing cannot install extensions`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.waitForExistence(timeout: 8))
        app.menuBars.menuBarItems["Window"].click()
        app.menuItems["Extensions"].firstMatch.click()
        let review = app.buttons["Review access"].firstMatch
        try #require(review.waitForExistence(timeout: 5))
        #expect(!review.isEnabled)
        #expect(!app.buttons["Allow in this space"].firstMatch.exists)
        #expect(!app.buttons["extensionSettings-blocker"].exists)
        #expect(!app.buttons["extensionSettings-video"].exists)
        app.separateWindowsForAudit()
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Extensions window, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("w", modifierFlags: .command)
        #expect(review.waitForNonExistence(timeout: 4))
    }
}
