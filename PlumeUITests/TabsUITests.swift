import AppKit
import Testing
import XCUIAutomation

/// Exercises pinning and reopening an offline page from the keyboard.
@MainActor struct TabsUITests {
    @Test func `Quit restores the pin without system scene restoration`() throws {
        let app = XCUIApplication.freshPlume()
        app.launchArguments += ["-uitest-session", UUID().uuidString]
        app.launch()
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        try #require(app.wait(for: .notRunning, timeout: 8))
        app.launch()
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 8))
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        app.typeKey("w", modifierFlags: .command)
        try #require(app.windows.firstMatch.waitForNonExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        try #require(app.wait(for: .notRunning, timeout: 8))
    }

    @Test(arguments: Appearance.allCases)
    func `An idle article wakes when selected`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-sleep")
        app.launch()
        let heading = app.webViews.firstMatch.staticTexts["Flight feathers"]
        try #require(heading.waitForExistence(timeout: 8))
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        app.typeKey("t", modifierFlags: .command)
        try #require(app.buttons["Pin tab"].waitForExistence(timeout: 5))
        try #require(heading.waitForExistence(timeout: 8))
        app.typeKey("9", modifierFlags: .command)
        let sleeping = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Asleep")).firstMatch
        try #require(sleeping.waitForExistence(timeout: 8))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Asleep, \(appearance)")
        sleeping.click()
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Waking, \(appearance)")
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        try #require(heading.waitForExistence(timeout: 8))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Awake, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }

    @Test(arguments: Appearance.allCases)
    func `A closed pin reopens in its window`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        let page = app.webViews.firstMatch
        try #require(page.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        app.buttons["Close tab"].click()
        try #require(page.waitForNonExistence(timeout: 5))
        try #require(app.buttons["Reopen pinned tab"].waitForExistence(timeout: 5))
        let picture = app.windows.firstMatch.screenshot()
        Attachment.record(picture.image, named: "Closed pin, \(appearance)")
        #expect(appearance.matches(picture))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("t", modifierFlags: [.shift, .command])
        try #require(page.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        #expect(app.buttons["Unpin tab"].exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Open pin, \(appearance)")
        app.typeKey("t", modifierFlags: .command)
        try #require(app.buttons["Pin tab"].waitForExistence(timeout: 5))
        app.typeKey("9", modifierFlags: .command)
        let first = app.buttons["tab-1"]
        try #require(first.waitForExistence(timeout: 5))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        first.click()
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        #expect(app.windows.count == 1)
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }
}
