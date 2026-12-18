import AppKit
import Testing
import XCUIAutomation

/// Verifies the current space’s download summary without contacting a server.
@MainActor struct DownloadsUITests {
    @Test(arguments: Appearance.allCases)
    func `An empty download list closes with Escape`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        defer { app.terminate() }
        let article = app.webViews.firstMatch.staticTexts["Flight feathers"]
        try #require(article.waitForExistence(timeout: 10))
        app.buttons["Downloads"].click()
        let empty = app.staticTexts["No downloads yet."]
        try #require(empty.waitForExistence(timeout: 5))
        try #require(app.helpTags.firstMatch.waitForNonExistence(timeout: 3))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Empty downloads, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey(.escape, modifierFlags: [])
        #expect(empty.waitForNonExistence(timeout: 5))
        #expect(article.exists)
    }
}
