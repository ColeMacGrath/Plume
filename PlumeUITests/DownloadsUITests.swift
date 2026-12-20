import AppKit
import Testing
import XCUIAutomation

/// Verifies the current space’s download summary without contacting a server.
@MainActor struct DownloadsUITests {
    @Test(arguments: Appearance.allCases)
    func `Pause and resume a transfer and refuse an absent saved file`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-transfers", "YES"]
        app.launch()
        defer { app.terminate() }
        let downloads = app.buttons["Downloads"]
        try #require(downloads.waitForExistence(timeout: 8))
        downloads.click()
        let showAll = app.buttons["Show all downloads"].firstMatch
        try #require(showAll.waitForExistence(timeout: 4))
        #expect(app.buttons["Pause"].firstMatch.exists)
        #expect(app.buttons["Resume"].firstMatch.exists)
        #expect(app.progressIndicators.firstMatch.exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Downloads popover, \(appearance)")
        app.typeKey(.escape, modifierFlags: [])
        try #require(showAll.waitForNonExistence(timeout: 4))
        downloads.click()
        try #require(showAll.waitForExistence(timeout: 4))
        showAll.click()
        let window = app.windows["Downloads"].firstMatch
        try #require(window.waitForExistence(timeout: 4))
        window.buttons["Pause"].firstMatch.click()
        try #require(window.staticTexts["Paused"].waitForExistence(timeout: 4))
        window.buttons["Resume"].firstMatch.click()
        try #require(window.buttons["Pause"].firstMatch.waitForExistence(timeout: 4))
        window.buttons["Show in Finder"].firstMatch.click()
        #expect(window.staticTexts["File missing or no longer verified."].waitForExistence(timeout: 4))
        app.separateWindowsForAudit()
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Downloads window, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("q", modifierFlags: .command)
        let quit = app.buttons["Stop and Quit"].firstMatch
        try #require(quit.waitForExistence(timeout: 5))
        quit.click()
    }

    @Test(arguments: Appearance.allCases)
    func `An empty download list closes with Escape`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        defer { app.terminate() }
        let article = app.webViews.firstMatch.staticTexts["Flight feathers"]
        try #require(article.waitForExistence(timeout: 10))
        #expect(!app.buttons["Downloads"].exists)
        app.menuBars.menuBarItems["Window"].click()
        app.menuItems["Downloads"].firstMatch.click()
        let empty = app.staticTexts["No downloads yet."]
        try #require(empty.waitForExistence(timeout: 5))
        try #require(app.helpTags.firstMatch.waitForNonExistence(timeout: 3))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Empty downloads, \(appearance)")
        app.separateWindowsForAudit()
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Downloads window, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey(.escape, modifierFlags: [])
        #expect(empty.waitForNonExistence(timeout: 5))
        #expect(article.exists)
    }
}
