import Testing
import XCUIAutomation

/// Checks the synthetic compact overlay without playing external media.
@MainActor struct FloatingVideoUITests {
    @Test(arguments: Appearance.allCases)
    func `Restore the player window with Escape`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-preview-floating", "YES"]
        app.launch()
        defer { app.terminate() }
        let restore = app.buttons["restoreVideo"]
        try #require(restore.waitForExistence(timeout: 7))
        app.windows.firstMatch.hover()
        #expect(app.staticTexts["birds.example"].firstMatch.exists)
        #expect(app.buttons["videoPlayback"].exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Floating controls, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey(.escape, modifierFlags: [])
        #expect(restore.waitForNonExistence(timeout: 4))
    }
}
