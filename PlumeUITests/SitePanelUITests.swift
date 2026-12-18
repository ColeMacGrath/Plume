import Testing
import XCUIAutomation

/// Exercises the native permission question using a simulated embedded caller.
@MainActor struct SitePanelUITests {
    @Test(arguments: Appearance.allCases)
    func `Escape stays on the page when a leave warning supersedes location`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-permission", "-uitest-location", "-uitest-location-leave"]
        app.launch()
        let stay = app.buttons["Stay"]
        try #require(stay.waitForExistence(timeout: 8))
        #expect(!app.buttons["Deny"].exists)
        let warning = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(warning))
        Attachment.record(warning.image, named: "Location leave, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey(.escape, modifierFlags: [])
        #expect(stay.waitForNonExistence(timeout: 5))
        #expect(!app.buttons["Deny"].exists)
        #expect(!app.buttons["Reset site permissions"].exists)
        #expect(app.staticTexts["Saved page"].exists)
    }

    @available(macOS 27, *)
    @Test(arguments: Appearance.allCases)
    func `Restored grants are visible before the page asks for location`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-saved-location", "-uitest-permission"]
        app.launch()
        try #require(app.buttons["Don’t allow"].waitForExistence(timeout: 8))
        app.typeKey(.escape, modifierFlags: [])
        try #require(app.buttons["Reset site permissions"].waitForExistence(timeout: 5))
        app.menuBars.menuBarItems["Window"].click()
        app.menuItems["Location Access"].click()
        let inspector = app.windows["Location Access"]
        try #require(inspector.textFields["locationSite"].waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        try #require(inspector.waitForNonExistence(timeout: 5))
        let duration = app.staticTexts["Until reset"]
        try #require(duration.waitForExistence(timeout: 5))
        #expect(app.staticTexts["Location"].exists)
        #expect(!app.staticTexts["Location allowed"].exists)
        let image = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(image))
        Attachment.record(image.image, named: "Location restored, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.buttons["Reset site permissions"].click()
        #expect(duration.waitForNonExistence(timeout: 5))
        #expect(app.staticTexts["Saved page"].exists)
    }

    @available(macOS 27, *)
    @Test func `A quit warning is reachable with only Location Access visible`() throws {
        let app = XCUIApplication.freshPlume()
        app.launchArguments += ["-uitest-scripts", "-uitest-script-save-failure"]
        app.launch()
        try #require(app.webViews.firstMatch.staticTexts["Ready to count"].waitForExistence(timeout: 10))
        app.typeKey("j", modifierFlags: [.command, .option])
        try #require(app.buttons["Block JavaScript"].waitForExistence(timeout: 5))
        app.typeKey("j", modifierFlags: [.command, .shift])
        try #require(app.buttons["Retry Save"].waitForExistence(timeout: 5))
        app.typeKey("m", modifierFlags: .command)
        app.menuBars.menuBarItems["Window"].click()
        app.menuItems["Location Access"].click()
        let inspector = app.windows["Location Access"]
        try #require(inspector.textFields["locationSite"].waitForExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        let quit = app.buttons["Quit Without Saving"]
        try #require(quit.waitForExistence(timeout: 5))
        try #require(quit.isHittable)
        app.buttons["Cancel"].click()
        try #require(quit.waitForNonExistence(timeout: 5))
        #expect(inspector.exists)
        app.typeKey("q", modifierFlags: .command)
        try #require(quit.waitForExistence(timeout: 5))
        quit.click()
        #expect(app.wait(for: .notRunning, timeout: 8))
    }

    @available(macOS 27, *)
    @Test(arguments: Appearance.allCases)
    func `A remembered site can be removed without a visit`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-saved-location")
        app.launch()
        let window = app.windows["Location Access"]
        #expect(!window.exists)
        // Inspect the grant with no site open, including during the window-wide audit.
        let browser = app.windows.firstMatch
        try #require(browser.waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        try #require(browser.waitForNonExistence(timeout: 5))
        app.menuBars.menuBarItems["Window"].click()
        app.menuItems["Location Access"].click()
        let field = window.textFields["locationSite"]
        try #require(field.waitForExistence(timeout: 5))
        field.click()
        field.typeText("birds.example")
        if appearance == .light {
            app.typeKey(.return, modifierFlags: [])
        } else {
            window.buttons["Check"].click()
        }
        let remove = window.buttons["Remove location access"]
        try #require(remove.waitForExistence(timeout: 5))
        #expect(window.staticTexts["Until reset"].exists)
        let picture = window.screenshot()
        #expect(appearance.matches(picture))
        Attachment.record(picture.image, named: "Location lookup, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        remove.click()
        #expect(window.staticTexts["No remembered location access for this site."].waitForExistence(timeout: 5))
        #expect(!remove.exists)
    }

    @Test(arguments: Appearance.allCases)
    func `Location grants can be ended from the trusted controls`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-permission", "-uitest-location"]
        app.launch()
        let once = app.buttons["Allow This Time Only"]
        try #require(once.waitForExistence(timeout: 8))
        #expect(app.buttons["Deny"].exists)
        #expect(
            app.staticTexts[
                "Deny or Escape closes other pages with one-time access. Reset and expiry close affected pages too. Save edits first."
            ].exists)
        #expect(app.buttons["Allow for a Day"].exists)
        #expect(app.buttons["Allow Forever"].exists)
        #expect(app.staticTexts["birds.example"].exists)
        let prompt = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(prompt))
        Attachment.record(prompt.image, named: "Location question, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        if appearance == .light {
            app.typeKey("a", modifierFlags: [.command, .shift])
        } else {
            app.buttons["Allow Forever"].click()
            try #require(app.staticTexts["Until reset"].waitForExistence(timeout: 5))
        }
        let active = app.staticTexts["Location allowed"]
        try #require(active.waitForExistence(timeout: 5))
        let granted = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(granted))
        Attachment.record(granted.image, named: "Location answer, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        let content = app.staticTexts["Saved page"]
        try #require(content.exists)
        app.buttons["Reset site permissions"].click()
        #expect(active.waitForNonExistence(timeout: 5))
        #expect(!app.staticTexts["Until reset"].exists)
        let title = app.staticTexts["recoveryHeading"]
        try #require(title.waitForExistence(timeout: 5))
        #expect(title.label == "Location access ended." || title.value as? String == "Location access ended.")
        #expect(!content.exists)
        let recovery = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(recovery))
        Attachment.record(recovery.image, named: "Location ended, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        try #require(!content.exists)
        if appearance == .light {
            app.typeKey(.return, modifierFlags: [])
        } else {
            app.buttons["Try again"].click()
        }
        // The reopened document requests location again. A reset must never authorize that request.
        try #require(once.waitForExistence(timeout: 5))
        #expect(!active.exists)
        #expect(!content.exists)
        app.typeKey(.escape, modifierFlags: [])
        try #require(once.waitForNonExistence(timeout: 5))
        #expect(content.waitForExistence(timeout: 5))
        #expect(!title.exists)
        #expect(!active.exists)
    }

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
        // The title can cross the window center. Check the margins of both the sidebar and document.
        #expect(appearance.matches(image, sampleLeadingPadding: true))
        #expect(appearance.matches(web.screenshot(), sampleLeadingPadding: true))
        Attachment.record(image.image, named: "Temporary, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("q", modifierFlags: .command)
        let quit = app.buttons["Quit Without Saving"]
        try #require(quit.waitForExistence(timeout: 5))
        #expect(!app.buttons["tab-1"].exists)
        #expect(!app.buttons["Downloads"].exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Quit warning, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.buttons["Cancel"].click()
        try #require(quit.waitForNonExistence(timeout: 5))
        try #require(app.buttons["tab-1"].waitForExistence(timeout: 5))
        #expect(app.buttons["Downloads"].exists)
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
        // Both notebook messages can cross the center. Check the sidebar and page margins separately.
        #expect(appearance.matches(on, sampleLeadingPadding: true))
        #expect(appearance.matches(web.screenshot(), sampleLeadingPadding: true))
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
        #expect(appearance.matches(off, sampleLeadingPadding: true))
        #expect(appearance.matches(web.screenshot(), sampleLeadingPadding: true))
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
