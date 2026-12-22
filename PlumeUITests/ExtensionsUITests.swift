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

    @Test(arguments: Appearance.allCases)
    func `A Chrome extension is reviewed before it is added`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-preview-extensions", "YES", "-preview-install", "YES"]
        app.launch()
        defer { app.terminate() }
        let add = app.buttons["Add Extension"].firstMatch
        try #require(add.waitForExistence(timeout: 8))
        #expect(app.staticTexts["Add “Moss Notes”?"].exists)
        #expect(app.staticTexts["https://garden.example/*"].exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Chrome install, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey(.escape, modifierFlags: [])
        #expect(add.waitForNonExistence(timeout: 4))
    }

    @Test(arguments: Appearance.allCases)
    func `Installed Chrome extensions are listed beside Safari extensions`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-preview-extensions", "YES"]
        app.launch()
        defer { app.terminate() }
        try #require(app.staticTexts["Fern Shade"].firstMatch.waitForExistence(timeout: 8))
        #expect(app.staticTexts["Garden Filter"].firstMatch.exists)
        #expect(app.buttons["openChromeStore"].firstMatch.exists)
        #expect(app.buttons["Remove…"].firstMatch.exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Chrome list, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }
}
