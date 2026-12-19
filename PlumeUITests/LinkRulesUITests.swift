import Testing
import XCUIAutomation

/// Uses disposable routes and never launches an external browser.
@MainActor struct LinkRulesUITests {
    @Test(arguments: Appearance.allCases)
    func `Browser discovery requires an explicit choice and never selects a handler`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-preview-rules", "YES"]
        app.launch()
        defer { app.terminate() }
        try #require(app.staticTexts["journal.example"].waitForExistence(timeout: 6))
        let empty = app.staticTexts["noBrowsers"]
        #expect(!empty.exists)
        app.descendants(matching: .any)["ruleTarget"].click()
        let discover = app.menuItems["Find browsers…"]
        try #require(discover.waitForExistence(timeout: 3))
        discover.click()
        #expect(empty.waitForExistence(timeout: 3))
        #expect(app.staticTexts["journal.example"].exists)
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }

    @Test(arguments: Appearance.allCases)
    func `Add and remove an exact domain`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-preview-rules", "YES"]
        app.launch()
        defer { app.terminate() }
        let field = app.textFields["ruleDomain"]
        try #require(app.staticTexts["journal.example"].waitForExistence(timeout: 6))
        field.click()
        field.typeText("notes.example")
        app.buttons["Add rule"].click()
        let added = app.staticTexts["notes.example"]
        try #require(added.waitForExistence(timeout: 4))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.buttons.matching(identifier: "removeRule").element(boundBy: 2).click()
        #expect(added.waitForNonExistence(timeout: 4))
    }
}
