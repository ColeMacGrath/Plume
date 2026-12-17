import AppKit
import Testing
import XCUIAutomation

/// Verifies that a local document reaches the window and closes from the keyboard.
@MainActor struct BrowserUITests {
    @Test(arguments: Appearance.allCases)
    func `A failed page stops announcing that it is opening`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-page-failure")
        app.launch()
        let message = "This page couldn’t open."
        let failure = app.staticTexts.matching(NSPredicate(format: "value == %@", message)).firstMatch
        try #require(failure.waitForExistence(timeout: 5))
        let opening = app.staticTexts.matching(NSPredicate(format: "value == %@", "Opening page…"))
        #expect(!opening.firstMatch.exists)
        let retry = app.buttons["Try again"]
        try #require(retry.waitForExistence(timeout: 5))
        let picture = app.windows.firstMatch.screenshot()
        Attachment.record(picture.image, named: "Failure, \(appearance)")
        #expect(appearance.matches(picture))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        retry.click()
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        #expect(!failure.exists)
        #expect(!retry.exists)
        #expect(app.windows.count == 1)
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }

    @Test(arguments: Appearance.allCases)
    func `A saved page is readable and closes with the window`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        let window = app.windows.firstMatch
        let page = window.webViews.firstMatch
        try #require(page.waitForExistence(timeout: 8))
        try #require(page.staticTexts["Flight feathers"].waitForExistence(timeout: 5))
        let picture = window.screenshot()
        Attachment.record(picture.image, named: "Page, \(appearance)")
        #expect(appearance.matches(picture))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("w", modifierFlags: .command)
        #expect(window.waitForNonExistence(timeout: 5))
    }

    @Test(arguments: Appearance.allCases)
    func `Keyboard navigation opens saved pages and traverses history`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-navigation")
        app.launch()
        func shows(_ text: String) -> Bool {
            app.staticTexts.matching(NSPredicate(format: "value == %@", text)).firstMatch.waitForExistence(timeout: 5)
        }
        let field = app.textFields["address"]
        try #require(field.waitForExistence(timeout: 5))
        for name in ["one.example", "two.example"] {
            app.typeKey("l", modifierFlags: .command)
            if name == "two.example" {
                try #require(field.value as? String == "https://one.example")
            }
            field.typeText(name)
            field.typeKey(.return, modifierFlags: [])
            try #require(shows(name))
        }
        let picture = app.windows.firstMatch.screenshot()
        Attachment.record(picture.image, named: "Navigation, \(appearance)")
        #expect(appearance.matches(picture))
        try #require(shows("Not secure"))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey(.leftArrow, modifierFlags: [.option, .command])
        try #require(shows("one.example"))
        app.typeKey(.rightArrow, modifierFlags: [.option, .command])
        try #require(shows("two.example"))
        app.typeKey("r", modifierFlags: .command)
        #expect(shows("Saved page 2 reloads 1"))
    }
}
