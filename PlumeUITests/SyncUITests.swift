import Foundation
import Testing
import XCUIAutomation

/// Exercises opt-in, manual refresh and cancellation with a disposable service.
@MainActor struct SyncUITests {
    @Test(arguments: Appearance.allCases)
    func choosePreviousDatabase(_ appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-sync", "-uitest-sync-legacy"]
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        app.typeKey(",", modifierFlags: .command)
        let window = app.windows["General"]
        let toggle = window.descendants(matching: .any)["cloudSwitch"].firstMatch
        try #require(toggle.waitForExistence(timeout: 6))
        toggle.click()
        try #require(app.buttons["Development"].waitForExistence(timeout: 4))
        app.typeKey(.escape, modifierFlags: [])
        try #require(app.buttons["Development"].waitForNonExistence(timeout: 4))
        #expect(!window.buttons["Sync now"].exists)
        toggle.click()
        try #require(app.buttons["Development"].waitForExistence(timeout: 4))
        Attachment.record(window.screenshot().image, named: "Choose previous database \(appearance)")
        app.buttons["Development"].click()
        #expect(window.buttons["Sync now"].waitForExistence(timeout: 4))
        let saved = window.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'Last synced' OR value BEGINSWITH 'Last synced'"))
        #expect(saved.firstMatch.waitForExistence(timeout: 4))
    }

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
