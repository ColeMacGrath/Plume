import AppKit
import Testing
import XCUIAutomation

/// What a person sees when Plume opens, and the window commands every Mac app has.
@MainActor
struct AppUITests {
    @Test func `Opening the app shows one window`() {
        let app = XCUIApplication.freshPlume()
        app.launch()
        #expect(app.windows.firstMatch.waitForExistence(timeout: 5))
        #expect(app.windows.count == 1)
    }

    @Test func `The keyboard opens another window and closes it again`() {
        let app = XCUIApplication.freshPlume()
        app.launch()
        #expect(app.windows.firstMatch.waitForExistence(timeout: 5))

        app.typeKey("n", modifierFlags: .command)
        #expect(app.windows.element(boundBy: 1).waitForExistence(timeout: 5))
        #expect(app.windows.count == 2)

        app.typeKey("w", modifierFlags: .command)
        #expect(app.windows.element(boundBy: 1).waitForNonExistence(timeout: 5))
        #expect(app.windows.count == 1)
    }

    @Test(arguments: Appearance.allCases)
    func `The window passes the accessibility audit`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        let window = app.windows.firstMatch
        #expect(window.waitForExistence(timeout: 5))
        let screenshot = window.screenshot()
        Attachment.record(screenshot.image, named: "Window, \(appearance)")
        #expect(appearance.matches(screenshot))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }
}
