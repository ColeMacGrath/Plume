import Foundation
import Testing
import XCUIAutomation

/// Uses an offline synthetic page in a new, nonrestoring window.
@MainActor struct SpacesUITests {
    @Test(arguments: Appearance.allCases)
    func `Switch a new space by click then return by keyboard`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launch()
        defer { app.terminate() }
        try #require(app.textFields["startSearch"].waitForExistence(timeout: 8))
        app.typeKey("m", modifierFlags: [.control, .command])
        let field = app.textFields["spaceName"].firstMatch
        try #require(field.waitForExistence(timeout: 4))
        field.click()
        app.typeText("Studio")
        app.typeKey(.return, modifierFlags: [])
        // The sidebar is a second button with the same name once the sheet closes.
        let item = app.buttons.matching(identifier: "chooseSpace").matching(
            NSPredicate(format: "label == %@", "Studio")
        ).firstMatch
        try #require(item.waitForExistence(timeout: 5))
        try app.performAccessibilityAudit { app.isSystemContainer($0) || app.isMisreadDate($0) }
        item.click()
        try #require(item.waitForNonExistence(timeout: 4))
        try #require(field.waitForNonExistence(timeout: 4))
        #expect(app.buttons["Studio"].firstMatch.exists)
        try #require(app.staticTexts["Studio"].firstMatch.waitForExistence(timeout: 4))
        app.typeKey(.leftArrow, modifierFlags: [.control, .option, .command])
        try #require(app.staticTexts["Personal"].firstMatch.waitForExistence(timeout: 4))
        let dots = app.buttons.matching(identifier: "spaceDot")
        let studio = dots.matching(NSPredicate(format: "label == %@", "Studio")).firstMatch
        let personal = dots.matching(NSPredicate(format: "label == %@", "Personal")).firstMatch
        try #require(studio.waitForExistence(timeout: 4))
        #expect(personal.isSelected)
        studio.click()
        try #require(app.staticTexts["Studio"].firstMatch.waitForExistence(timeout: 4))
        #expect(studio.isSelected)
        #expect(!personal.isSelected)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Space dots, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) || app.isMisreadDate($0) }
    }

    @Test(arguments: Appearance.allCases)
    func `Private browsing keeps its identity and forgets the page`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launch()
        defer { app.terminate() }
        try #require(app.textFields["startSearch"].waitForExistence(timeout: 8))
        // Leave both windows on screen. A covered start page otherwise gets
        // sampled against the foreground web page during the contrast audit.
        func compact(_ target: XCUIElement) {
            let change = 800 - target.frame.width
            guard change < 0 else { return }
            let corner = target.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
                .withOffset(CGVector(dx: -2, dy: -2))
            corner.click(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: change, dy: 0)))
        }
        app.typeKey("n", modifierFlags: [.shift, .command])
        let marker = app.descendants(matching: .any)["privateWindow"].firstMatch
        try #require(marker.waitForExistence(timeout: 6))
        let window = app.windows.containing(.any, identifier: "privateWindow").firstMatch
        let field = window.textFields["startSearch"]
        try #require(field.waitForExistence(timeout: 5))
        compact(window)
        app.separateWindowsForAudit()
        field.click()
        app.typeText("tidewater.example")
        app.typeKey(.return, modifierFlags: [])
        try #require(window.webViews.firstMatch.waitForExistence(timeout: 8))
        #expect(!window.buttons["sharePage"].exists)
        #expect(!window.buttons["Downloads"].firstMatch.exists)
        app.menuBars.menuBarItems["File"].click()
        app.menuItems["Downloads"].firstMatch.click()
        let done = app.buttons["Done"].firstMatch
        try #require(done.waitForExistence(timeout: 4))
        #expect(app.staticTexts["No downloads yet."].firstMatch.exists)
        done.click()
        try #require(done.waitForNonExistence(timeout: 4))
        app.typeKey("s", modifierFlags: .command)
        try #require(window.buttons["Hide Sidebar"].waitForNonExistence(timeout: 3))
        #expect(marker.exists)
        #expect(marker.label == "Private window")
        #expect(!window.staticTexts["Closing clears site data. Downloaded files stay on disk."].exists)
        app.typeKey("s", modifierFlags: .command)
        try #require(window.buttons["Private"].waitForExistence(timeout: 4))
        #expect(window.buttons["Private"].isHittable)
        #expect(window.buttons["Private"].frame.height <= 32)
        app.typeKey("s", modifierFlags: .command)
        app.typeKey("t", modifierFlags: .command)
        try #require(window.textFields["commandSearch"].waitForExistence(timeout: 4))
        #expect(!window.descendants(matching: .any)["suggestions"].exists)
        app.typeKey(.escape, modifierFlags: [])
        try app.performAccessibilityAudit { app.isSystemContainer($0) || app.isMisreadDate($0) }
        app.typeKey("w", modifierFlags: .command)
        // Close Tab returns to the empty private start page. Close Window ends the session.
        try #require(window.webViews.firstMatch.waitForNonExistence(timeout: 5))
        try #require(field.waitForExistence(timeout: 5))
        #expect(marker.exists)
        app.typeKey("w", modifierFlags: [.command, .shift])
        try #require(marker.waitForNonExistence(timeout: 5))
        app.typeKey("n", modifierFlags: [.shift, .command])
        try #require(marker.waitForExistence(timeout: 5))
        #expect(!app.webViews.firstMatch.exists)
        app.typeKey("w", modifierFlags: .command)
    }
}
