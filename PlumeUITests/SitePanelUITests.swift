import Testing
import XCUIAutomation

/// Exercises the native permission question using a simulated embedded caller.
@MainActor struct SitePanelUITests {
    @Test(arguments: Appearance.allCases)
    func `Answer and take back device access`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-permission")
        app.launch()
        let question = app.buttons["Allow"]
        try #require(question.waitForExistence(timeout: 6))
        #expect(app.staticTexts["calls.example"].exists)
        #expect(app.staticTexts["Embedded in birds.example"].exists)
        let permissionPicture = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(permissionPicture))
        Attachment.record(permissionPicture.image, named: "Permission, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        if appearance == .light {
            app.typeKey("a", modifierFlags: [.command, .shift])
        } else {
            app.typeKey(.escape, modifierFlags: [])
        }
        let reset = app.buttons["Reset site permissions"]
        try #require(reset.waitForExistence(timeout: 4))
        #expect(!question.exists)
        #expect(app.staticTexts.matching(identifier: "Embedded").count == 2)
        #expect(app.staticTexts.matching(identifier: "calls.example").count == 2)
        #expect(app.staticTexts["Camera"].exists)
        #expect(app.staticTexts["Microphone"].exists)
        let choice = appearance == .light ? "Allowed" : "Blocked"
        #expect(app.staticTexts.matching(identifier: choice).count == 2)
        let camera = app.staticTexts["Camera on"]
        let microphone = app.staticTexts["Microphone on"]
        #expect(camera.exists == (appearance == .light))
        #expect(microphone.exists == (appearance == .light))
        let decisionPicture = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(decisionPicture))
        Attachment.record(decisionPicture.image, named: "Decision, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        reset.click()
        #expect(reset.waitForNonExistence(timeout: 4))
        #expect(!camera.exists)
        #expect(!microphone.exists)
    }

    @Test(arguments: Appearance.allCases)
    func `An active camera stays visible during a microphone question`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-permission", "-uitest-reduced-permission"]
        app.launch()
        let allow = app.buttons["Allow"]
        try #require(allow.waitForExistence(timeout: 6))
        #expect(app.staticTexts["Use your microphone?"].exists)
        #expect(app.buttons["Don’t allow"].exists)
        let camera = app.staticTexts["Camera on"]
        #expect(camera.exists)
        let reset = app.buttons["Reset site permissions"]
        try #require(reset.exists)
        let reducedPicture = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(reducedPicture))
        Attachment.record(reducedPicture.image, named: "Reduced, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        reset.click()
        #expect(allow.waitForNonExistence(timeout: 4))
        #expect(!camera.exists)
    }
}
