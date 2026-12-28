import Foundation
import Testing
import XCUIAutomation

/// Exercises opt-in, manual refresh and cancellation with a disposable service.
@MainActor struct SyncUITests {
    @Test(arguments: Appearance.allCases)
    func enableAfterUpgrade(_ appearance: Appearance) throws {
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
        try #require(window.buttons["Sync now"].waitForExistence(timeout: 4))
        #expect(!app.buttons["Development"].exists && !app.buttons["Production"].exists)
        let saved = window.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'Last synced' OR value BEGINSWITH 'Last synced'"))
        #expect(saved.firstMatch.waitForExistence(timeout: 4))
        window.buttons["Sync now"].click()
        let message = window.staticTexts["Sync paused. The previous iCloud copy is missing."]
        try #require(message.waitForExistence(timeout: 4))
        Attachment.record(window.screenshot().image, named: "Missing copy \(appearance)")
        toggle.click()
        #expect(window.buttons["Sync now"].waitForNonExistence(timeout: 3))
    }

    /// The notice makes its own window inactive.
    ///
    /// It once closed and opened itself without end because of that.
    @Test(arguments: Appearance.allCases, ["OK", "Turn off"])
    func `The notice about sync stays until it is answered`(appearance: Appearance, answer: String) async throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-sync", "-uitest-sync-notice"]
        app.launch()
        defer { app.terminate() }
        let button = app.sheets.buttons[answer].firstMatch
        try #require(button.waitForExistence(timeout: 10))
        for _ in 0..<12 {
            try await Task.sleep(for: .milliseconds(250))
            #expect(app.sheets.count == 1 && button.isHittable)
        }
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Sync notice \(appearance)")
        // macOS dims the page behind a question on purpose.
        let sheet = app.sheets.firstMatch.frame
        try app.performAccessibilityAuditAtAnyScale { issue in
            issue.auditType == .contrast && issue.element.map { !sheet.contains($0.frame) } == true
        }
        button.click()
        #expect(app.sheets.firstMatch.waitForNonExistence(timeout: 4))
        app.typeKey(",", modifierFlags: .command)
        let window = app.windows["General"]
        let toggle = window.descendants(matching: .any)["cloudSwitch"].firstMatch
        try #require(toggle.waitForExistence(timeout: 6))
        #expect(toggle.value as? Int == (answer == "OK" ? 1 : 0))
        #expect(window.buttons["Sync now"].exists == (answer == "OK"))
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
        try app.performAccessibilityAuditAtAnyScale()
        toggle.click()
        #expect(refresh.waitForNonExistence(timeout: 3))
        app.typeKey("w", modifierFlags: .command)
        #expect(window.waitForNonExistence(timeout: 4))
    }
}
