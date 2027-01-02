import Testing
import XCUIAutomation

/// Exercises a synthetic command field in an offline window.
@MainActor struct CommandBarUITests {
    @Test(arguments: Appearance.allCases, [false, true])
    func commandOverStart(appearance: Appearance, hidden: Bool) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-start", "YES", "-uitest-command", "YES"]
        if hidden { app.launchArguments += ["-uitest-hidden", "YES"] }
        app.launch()
        defer { app.terminate() }
        let start = app.textFields["startSearch"]
        try #require(start.waitForExistence(timeout: 8))
        #expect(!app.webViews.firstMatch.exists)
        app.typeKey("t", modifierFlags: .command)
        let field = app.textFields["commandSearch"]
        try #require(field.waitForExistence(timeout: 4))
        app.enter("sea star")
        #expect(field.value as? String == "sea star")
        #expect(!start.exists)
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey("t", modifierFlags: .command)
        try #require(start.waitForExistence(timeout: 4))
        #expect(!field.exists)
        app.typeKey("t", modifierFlags: .command)
        try #require(field.waitForExistence(timeout: 4))
        #expect(field.value as? String != "sea star")
        app.typeKey(.escape, modifierFlags: [])
        #expect(start.waitForExistence(timeout: 4))
    }

    @Test(arguments: Appearance.allCases)
    func `Crowded command results include a saved page and a visit without changing the phrase`(appearance: Appearance)
        throws
    {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-sidebar", "YES", "-preview-command-library", "YES"]
        app.launch()
        defer { app.terminate() }
        try #require(app.buttons["tab-7"].waitForExistence(timeout: 8))
        app.typeKey("t", modifierFlags: .command)
        let field = app.textFields["commandSearch"]
        try #require(field.waitForExistence(timeout: 4))
        let fieldTop = field.frame.minY
        app.typeText("example")
        let matches = app.buttons.matching(identifier: "commandMatch")
        try #require(matches.element(boundBy: 4).waitForExistence(timeout: 4))
        #expect(field.frame.minY == fieldTop)
        #expect(matches.element(boundBy: 2).label.contains("maps.example"))
        #expect(matches.element(boundBy: 3).label.contains("chart.example"))
        #expect(matches.element(boundBy: 4).label.contains("cove.example"))
        app.typeKey(.upArrow, modifierFlags: [])
        #expect(field.value as? String == "example")
        #expect(matches.element(boundBy: 4).isSelected)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Search sources, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        try #require(matches.element(boundBy: 1).waitForNonExistence(timeout: 4))
        #expect(field.frame.minY == fieldTop)
        #expect(field.value as? String == "")
        app.typeKey(.escape, modifierFlags: [])
        #expect(field.waitForNonExistence(timeout: 4))
    }

    @Test(arguments: Appearance.allCases)
    func `Switch between three tabs and find the original document`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-sidebar", "YES"]
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.staticTexts["Winter in the tide pools"].waitForExistence(timeout: 10))
        app.buttons["tab-8"].click()
        app.buttons["tab-9"].click()
        app.typeKey(.tab, modifierFlags: .control)
        #expect(app.buttons["tab-8"].isSelected)
        app.typeKey(.tab, modifierFlags: .control)
        #expect(app.buttons["tab-9"].isSelected)
        app.typeKey("t", modifierFlags: .command)
        let scope = app.buttons["textScope"]
        try #require(scope.waitForExistence(timeout: 4))
        scope.click()
        app.textFields["commandSearch"].click()
        app.typeText("anemones")
        try #require(app.buttons["textMatch"].firstMatch.waitForExistence(timeout: 5))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Command window, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.return, modifierFlags: [])
        try #require(scope.waitForNonExistence(timeout: 4))
        #expect(app.buttons["tab-7"].isSelected)
    }

    @Test(arguments: Appearance.allCases)
    func savedMatchAndToggle(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-sidebar", "YES", "-preview-command-library", "YES"]
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.staticTexts["Winter in the tide pools"].waitForExistence(timeout: 10))
        app.typeKey("t", modifierFlags: .command)
        let field = app.textFields["commandSearch"]
        try #require(field.waitForExistence(timeout: 4))
        app.typeText("maps")
        let matches = app.buttons.matching(identifier: "commandMatch")
        let pin = matches.matching(NSPredicate(format: "label CONTAINS %@", "maps.example")).firstMatch
        try #require(pin.waitForExistence(timeout: 4))
        #expect(pin.isSelected)
        #expect(field.value as? String == "maps")
        app.typeKey(.upArrow, modifierFlags: [])
        #expect(matches.firstMatch.isSelected)
        app.typeKey(.downArrow, modifierFlags: [])
        #expect(pin.isSelected)
        app.typeKey(.return, modifierFlags: [])
        try #require(field.waitForNonExistence(timeout: 4))
        #expect(app.staticTexts["maps.example"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey("t", modifierFlags: .command)
        try #require(field.waitForExistence(timeout: 4))
        app.typeText("chart")
        let bookmark = matches.matching(NSPredicate(format: "label CONTAINS %@", "chart.example")).firstMatch
        try #require(bookmark.waitForExistence(timeout: 4))
        #expect(bookmark.isSelected)
        #expect(field.value as? String == "chart")
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Saved command match, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey("t", modifierFlags: .command)
        try #require(field.waitForNonExistence(timeout: 4))
        #expect(app.staticTexts["maps.example"].firstMatch.exists)
    }

    @Test(arguments: Appearance.allCases)
    func `Choose a local destination without replacing the draft`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-sidebar", "YES", "-uitest-command", "YES"]
        app.launch()
        defer { app.terminate() }
        try #require(app.buttons["New tab"].waitForExistence(timeout: 8))
        app.typeKey("t", modifierFlags: .command)
        let field = app.textFields["commandSearch"]
        try #require(field.waitForExistence(timeout: 5))
        app.enter("sea star")
        #expect(field.value as? String == "sea star")
        #expect(!app.buttons["tab-7"].exists)
        let setting = app.descendants(matching: .any)["suggestions"]
        #if PLUME_STORE
            // The App Store version asks before the first phrase leaves this Mac.
            let allow = app.buttons["allowSuggestions"].firstMatch
            try #require(allow.waitForExistence(timeout: 3))
            #expect(app.buttons["refuseSuggestions"].firstMatch.exists && !setting.exists)
            try app.performAccessibilityAuditAtAnyScale()
            allow.click()
            #expect(allow.waitForNonExistence(timeout: 3))
        #endif
        let suggestion = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "sea star habitat")).firstMatch
        try #require(suggestion.waitForExistence(timeout: 4))
        #expect(!setting.exists)
        #expect(!app.buttons["refuseSuggestions"].exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Search suggestions, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        field.click()
        app.typeKey(.downArrow, modifierFlags: [])
        #expect(field.value as? String == "sea star")
        app.typeKey(.return, modifierFlags: [])
        try #require(field.waitForNonExistence(timeout: 3))
        #expect(app.staticTexts["stars.example"].waitForExistence(timeout: 5))
        app.typeKey("t", modifierFlags: .command)
        try #require(field.waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        #expect(field.waitForNonExistence(timeout: 3))
        #expect(app.buttons["tab-7"].waitForExistence(timeout: 4))
    }
}
