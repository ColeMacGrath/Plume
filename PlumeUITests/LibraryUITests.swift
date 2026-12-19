import AppKit
import Testing
import XCUIAutomation

/// Exercises the ordinary history warning with a deliberately unavailable store.
@MainActor struct LibraryUITests {
    @Test(arguments: Appearance.allCases)
    func `Filter and restore a sleeping tab`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-preview-archive", "YES"]
        app.launch()
        defer { app.terminate() }
        let field = app.textFields["librarySearch"].firstMatch
        try #require(field.waitForExistence(timeout: 8))
        field.click()
        field.typeText("marsh.example")
        let row = app.buttons["libraryDestination"].firstMatch
        try #require(row.waitForExistence(timeout: 4))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Archive, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        row.click()
        #expect(field.waitForNonExistence(timeout: 5))
        #expect(app.staticTexts["Saved page"].firstMatch.waitForExistence(timeout: 5))
    }

    @Test(arguments: Appearance.allCases)
    func `Filter visits, remove one and open a new bookmark`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-preview-library", "YES"]
        app.launch()
        defer { app.terminate() }
        let search = app.textFields["librarySearch"].firstMatch
        try #require(search.waitForExistence(timeout: 8))
        search.click()
        search.typeText("marsh.example")
        let actions = app.descendants(matching: .any)["visitActions"].firstMatch
        try #require(actions.waitForExistence(timeout: 4))
        actions.click()
        app.menuItems["Delete this visit"].firstMatch.click()
        let confirm = app.buttons["Delete"].firstMatch
        try #require(confirm.waitForExistence(timeout: 4))
        confirm.click()
        try #require(app.staticTexts["No entries here"].waitForExistence(timeout: 4))
        app.buttons["Add bookmark"].firstMatch.click()
        let address = app.textFields["bookmarkAddress"].firstMatch
        try #require(address.waitForExistence(timeout: 4))
        address.click()
        // Some layouts drop a synthesized colon inside a URL. Verify the full
        // fixture in the field before testing the library’s strict validation.
        address.typeText("https")
        address.typeKey(":", modifierFlags: [])
        address.typeText("//notes.example/")
        try #require(address.value as? String == "https://notes.example/")
        let folder = app.textFields["bookmarkFolder"].firstMatch
        folder.click()
        folder.typeText("Research")
        app.buttons["Save"].firstMatch.click()
        let item = app.buttons["libraryDestination"].firstMatch
        try #require(item.waitForExistence(timeout: 4))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        item.click()
        #expect(search.waitForNonExistence(timeout: 4))
        #expect(app.staticTexts["Saved page"].firstMatch.waitForExistence(timeout: 5))
    }

    @Test(arguments: Appearance.allCases)
    func `A failed history save keeps the page and keyboard available`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-history-failure")
        app.launch()
        defer { app.terminate() }
        let heading = app.webViews.firstMatch.staticTexts["Flight feathers"]
        try #require(heading.waitForExistence(timeout: 8))
        try #require(app.staticTexts["Some visits couldn’t be saved to history."].waitForExistence(timeout: 5))
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.offersTabCommand("Unpin tab", timeout: 5))
        let shot = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(shot))
        Attachment.record(shot.image, named: "History, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }
}
