import Testing
import XCUIAutomation

/// Simulates a verified site without system notification access.
@MainActor struct SiteNotificationsUITests {
    @Test(arguments: Appearance.allCases)
    func `A long site stays readable and Escape dismisses without access`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-preview-alerts", "YES", "-preview-long-site", "YES"]
        app.launch()
        defer { app.terminate() }
        let allow = app.buttons["allowAlerts"]
        try #require(allow.waitForExistence(timeout: 6))
        let authority = String(repeating: "subdomain.", count: 16) + "birds.example"
        #expect(app.displaysAuthority(authority))
        #expect(app.staticTexts["watcherCount"].exists)
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey(.escape, modifierFlags: [])
        #expect(allow.waitForNonExistence(timeout: 3))
        #expect(!app.buttons["stopAlerts"].exists)
    }

    @Test(arguments: Appearance.allCases)
    func `Allow one tab then stop its alerts`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-preview-alerts", "YES"]
        app.launch()
        defer { app.terminate() }
        let allow = app.buttons["allowAlerts"]
        try #require(allow.waitForExistence(timeout: 6))
        allow.click()
        let stop = app.buttons["stopAlerts"]
        try #require(stop.waitForExistence(timeout: 5))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        stop.click()
        #expect(allow.waitForExistence(timeout: 3))
    }
}
