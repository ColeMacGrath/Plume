import Testing
import XCUIAutomation

/// Uses a local simulated response in place of a live verified link.
@MainActor struct PeekUITests {
    @Test(arguments: Appearance.allCases, [false, true])
    func `Keep or dismiss an isolated card`(appearance: Appearance, keep: Bool) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-sidebar", "YES", "-preview-peek", "YES"]
        app.launch()
        defer { app.terminate() }
        let action = app.buttons["keepPeek"]
        try #require(action.waitForExistence(timeout: 10))
        #expect(app.staticTexts["previewAuthority"].exists)
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        if keep { action.click() } else { app.typeKey(.escape, modifierFlags: []) }
        try #require(action.waitForNonExistence(timeout: 5))
        let title = keep ? "How sea stars heal" : "Winter in the tide pools"
        #expect(app.webViews.firstMatch.staticTexts[title].waitForExistence(timeout: 8))
    }
}
