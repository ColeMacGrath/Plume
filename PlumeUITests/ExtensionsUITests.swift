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
        let notice = app.staticTexts["Extensions need an ordinary space with local storage."].firstMatch
        try #require(notice.waitForExistence(timeout: 5))
        #expect(!app.buttons["Review access"].firstMatch.exists)
        #expect(!app.buttons["Allow in this space"].firstMatch.exists)
        app.separateWindowsForAudit()
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Extensions window, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("w", modifierFlags: .command)
        #expect(notice.waitForNonExistence(timeout: 4))
    }
}
