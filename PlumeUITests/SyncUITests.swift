import Testing
import XCUIAutomation

/// Exercises opt-in, manual refresh and cancellation with a disposable service.
@MainActor struct SyncUITests {
    @Test(arguments: Appearance.allCases)
    func preferences(_ appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-sync")
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        app.typeKey(",", modifierFlags: .command)
        let window = app.windows["General"]
        let toggle = window.descendants(matching: .any)["cloudSwitch"].firstMatch
        try #require(toggle.waitForExistence(timeout: 6))
        let refresh = window.buttons["Sync now"]
        #expect(!refresh.exists)
        toggle.click()
        try #require(refresh.waitForExistence(timeout: 4))
        refresh.click()
        app.separateWindowsForAudit()
        Attachment.record(window.screenshot().image, named: "iCloud settings \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        toggle.click()
        #expect(refresh.waitForNonExistence(timeout: 3))
        app.typeKey("w", modifierFlags: .command)
        #expect(window.waitForNonExistence(timeout: 4))
    }
}
