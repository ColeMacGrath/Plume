import Testing
import XCUIAutomation

/// Exercises the native permission question using a simulated embedded caller.
@MainActor struct SitePanelUITests {
    @Test func `Quitting with a temporary block requires explicit confirmation`() throws {
        let app = XCUIApplication.freshPlume()
        app.launchArguments += ["-uitest-scripts", "-uitest-script-save-failure"]
        app.launch()
        try #require(app.webViews.firstMatch.staticTexts["Ready to count"].waitForExistence(timeout: 10))
        app.typeKey("j", modifierFlags: [.command, .option])
        try #require(app.buttons["Block JavaScript"].waitForExistence(timeout: 5))
        app.typeKey("j", modifierFlags: [.command, .shift])
        app.typeKey("q", modifierFlags: .command)
        let quit = app.buttons["Quit Without Saving"]
        try #require(quit.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        try #require(quit.waitForNonExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        try #require(quit.waitForExistence(timeout: 5))
        quit.click()
        #expect(app.wait(for: .notRunning, timeout: 8))
    }

    @Test(arguments: Appearance.allCases)
    func `A temporary script block survives reload and cancelled quit`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-scripts", "-uitest-script-save-failure"]
        app.launch()
        let web = app.webViews.firstMatch
        try #require(web.staticTexts["Ready to count"].waitForExistence(timeout: 10))
        app.typeKey("j", modifierFlags: [.command, .option])
        try #require(app.buttons["Block JavaScript"].waitForExistence(timeout: 5))
        app.typeKey("j", modifierFlags: [.command, .shift])
        app.typeKey("r", modifierFlags: .command)
        try #require(web.staticTexts["Notebook is read-only"].waitForExistence(timeout: 6))
        let notice = app.staticTexts["Couldn’t save. This block lasts until you quit."]
        try #require(notice.waitForExistence(timeout: 5))
        let image = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(image))
        Attachment.record(image.image, named: "Temporary, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("q", modifierFlags: .command)
        let quit = app.buttons["Quit Without Saving"]
        try #require(quit.waitForExistence(timeout: 5))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Quit warning, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.buttons["Cancel"].click()
        try #require(quit.waitForNonExistence(timeout: 5))
        try #require(notice.exists)
        app.buttons["Retry Save"].click()
        try #require(notice.waitForNonExistence(timeout: 5))
        #expect(app.buttons["Allow JavaScript"].exists)
        #expect(!web.buttons["Count a bird"].isEnabled)
    }

    @Test(arguments: Appearance.allCases)
    func `A site choice changes the next loaded page`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-scripts")
        app.launch()
        let web = app.webViews.firstMatch
        let count = web.buttons["Count a bird"]
        try #require(count.waitForExistence(timeout: 10))
        count.click()
        try #require(web.staticTexts["One bird recorded"].waitForExistence(timeout: 5))
        app.typeKey("j", modifierFlags: [.command, .option])
        try #require(app.buttons["Block JavaScript"].waitForExistence(timeout: 5))
        let on = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(on))
        Attachment.record(on.image, named: "Scripts, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("j", modifierFlags: [.command, .shift])
        try #require(
            app.staticTexts["Reload to block JavaScript. It’s still on for this page."].waitForExistence(timeout: 5))
        #expect(web.staticTexts["One bird recorded"].exists)
        app.typeKey("r", modifierFlags: .command)
        try #require(web.staticTexts["Notebook is read-only"].waitForExistence(timeout: 6))
        #expect(!count.isEnabled)
        app.typeKey("j", modifierFlags: [.command, .option])
        try #require(app.buttons["Allow JavaScript"].waitForExistence(timeout: 5))
        let off = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(off))
        Attachment.record(off.image, named: "Blocked, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.buttons["Allow JavaScript"].click()
        try #require(
            app.staticTexts["Reload to allow JavaScript. It’s still off on this page."].waitForExistence(timeout: 5))
        app.typeKey("r", modifierFlags: .command)
        try #require(web.staticTexts["Ready to count"].waitForExistence(timeout: 6))
        #expect(count.isEnabled)
    }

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
