import Testing
import XCUIAutomation

/// Exercises the native permission question using a simulated embedded caller.
@MainActor struct SitePanelUITests {
    #if PLUME_STORE
        /// With one engine there is nothing to tell apart.
        private static let clearSite = "Clear site data…"
        private static let clearSpace = "Clear space data…"
    #else
        private static let clearSite = "Clear WebKit site data…"
        private static let clearSpace = "Clear WebKit space data…"
    #endif

    #if !PLUME_STORE
        /// Exercises desktop consent and the sidebar access indicator without accessing any hardware.
        @Test(arguments: Appearance.allCases)
        func screenConsent(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-permission", "-uitest-screen"]
            app.launch()
            defer { app.terminate() }
            let restoreSize = try app.sizeDocumentForAudit()
            defer { restoreSize() }
            let share = app.buttons["Share once"]
            try #require(share.waitForExistence(timeout: 6))
            #expect(app.staticTexts["birds.example"].exists)
            let shot = app.windows.firstMatch.screenshot()
            #expect(appearance.matches(shot))
            Attachment.record(shot.image, named: "Screen consent, \(appearance)")
            // A pointer left on a control by an earlier test would add its help tag to the audit.
            let center = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6))
            center.hover()
            try app.performAccessibilityAuditAtAnyScale()
            let access = app.buttons["end-call-1"]
            let floating = app.staticTexts["captureSite"]
            if appearance == .dark {
                app.typeKey(.escape, modifierFlags: [])
                #expect(share.waitForNonExistence(timeout: 3))
                #expect(!access.exists)
            } else {
                share.click()
                try #require(access.waitForExistence(timeout: 4))
                #expect(share.waitForNonExistence(timeout: 3))
                Attachment.record(app.windows.firstMatch.screenshot().image, named: "Screen access")
                try app.performAccessibilityAuditAtAnyScale()
                center.hover()
                app.typeKey("s", modifierFlags: .command)
                try #require(access.waitForNonExistence(timeout: 4))
                #expect(floating.waitForExistence(timeout: 4))
                #expect(!app.buttons["Reset site permissions"].exists)
                app.typeKey("s", modifierFlags: .command)
                try #require(access.waitForExistence(timeout: 4))
                #expect(!floating.exists)
                app.typeKey("w", modifierFlags: .command)
                #expect(access.waitForNonExistence(timeout: 4))
            }
        }
    #endif

    /// Exercises the WebKit permission presentation without accessing devices.
    @Test(arguments: Appearance.allCases)
    func webKitCall(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-permission", "-uitest-webkit-call"]
        app.launch()
        defer { app.terminate() }
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        let allow = app.buttons["Allow"]
        try #require(allow.waitUntilReady(timeout: 8))
        #expect(!app.buttons["Share once"].exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "WebKit call consent, \(appearance)")
        allow.click()
        let access = app.buttons["end-call-1"]
        try #require(access.waitForExistence(timeout: 5))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "WebKit sidebar, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        #expect(app.buttons["close-tab-1"].exists)
        // Clicking the AX button directly scrolls the row out from under the pointer.
        let window = app.windows.firstMatch
        let point = access.frame
        try #require(point.width > 0 && point.height > 0 && window.frame.contains(point))
        window.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: point.midX - window.frame.minX, dy: point.midY - window.frame.minY)
        ).click()
        #expect(access.waitForNonExistence(timeout: 4))
        #expect(app.buttons["tab-1"].exists)
    }

    /// The words come from the same place as on iPhone and iPad, and name the Mac’s own settings.
    @Test(arguments: ["microphone", "camera"])
    func `A device that macOS blocks is explained above the page`(device: String) throws {
        let app = XCUIApplication.freshPlume(in: .light)
        app.launchArguments += ["-uitest-permission", "-uitest-webkit-call", "-uitest-blocked", device]
        app.launch()
        defer { app.terminate() }
        let allow = app.buttons["Allow"]
        try #require(allow.waitUntilReady(timeout: 8))
        let start = "macOS blocked the \(device). In System Settings"
        let words = app.staticTexts.matching(
            NSPredicate(format: "value BEGINSWITH %@ OR label BEGINSWITH %@", start, start)
        ).firstMatch
        #expect(!words.exists)
        allow.click()
        try #require(words.waitForExistence(timeout: 5))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Blocked \(device)")
        #expect(!app.buttons["end-call-1"].exists)
        app.buttons["Dismiss"].firstMatch.click()
        #expect(words.waitForNonExistence(timeout: 4))
        // What covers the page for a moment doesn’t bring a closed notice back.
        app.typeKey("l", modifierFlags: .command)
        app.typeKey(.escape, modifierFlags: [])
        #expect(!words.waitForExistence(timeout: 2))
    }

    // A popover closes if the test clicks a control outside its visible viewport.
    private func reveal(_ item: XCUIElement, in app: XCUIApplication) throws {
        let panel = app.popovers.firstMatch
        try #require(panel.waitForExistence(timeout: 4))
        try #require(item.waitForExistence(timeout: 4))
        for _ in 0..<6 {
            let visible = panel.frame.insetBy(dx: 8, dy: 12)
            if visible.minY <= item.frame.minY, visible.maxY >= item.frame.maxY,
                panel.frame.contains(item.frame), item.isHittable
            {
                return
            }
            panel.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: item.frame.midY > visible.midY ? -130 : 130)
        }
        if !panel.frame.contains(item.frame) {
            Attachment.record(panel.screenshot().image, named: "Site control outside viewport")
        }
        try #require(panel.frame.contains(item.frame))
        try #require(item.isHittable)
    }

    private func togglePrivacy(in app: XCUIApplication) throws {
        let section = app.popovers.firstMatch.disclosureTriangles["Privacy and security"].firstMatch
        try reveal(section, in: app)
        section.click()
    }

    #if !PLUME_STORE
        @Test(arguments: Appearance.allCases)
        func extraTracking(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-scripts", "YES"]
            app.launch()
            defer { app.terminate() }
            try #require(app.webViews.firstMatch.staticTexts["Ready to count"].waitForExistence(timeout: 10))
            app.typeKey("j", modifierFlags: [.command, .option])
            let extra = app.descendants(matching: .any)["extra-tracking"].firstMatch
            let fingerprint = app.descendants(matching: .any)["fingerprinting"].firstMatch
            try togglePrivacy(in: app)
            try reveal(extra, in: app)
            #expect(extra.value as? Int == 0)
            #expect(fingerprint.value as? Int == 1)
            app.typeKey(.escape, modifierFlags: [])
            try #require(app.popovers.firstMatch.waitForNonExistence(timeout: 3))
            app.typeKey(",", modifierFlags: .command)
            let settings = app.windows["General"]
            try #require(settings.waitForExistence(timeout: 4))
            let ordinary = settings.descendants(matching: .any)["ordinaryExtraTracking"].firstMatch
            try #require(ordinary.waitForExistence(timeout: 4))
            for _ in 0..<12 where !ordinary.isHittable {
                settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -140)
            }
            #expect(ordinary.value as? Int == 0)
            ordinary.click()
            #expect(ordinary.value as? Int == 1)
            app.typeKey("w", modifierFlags: .command)
            try #require(settings.waitForNonExistence(timeout: 4))
            app.typeKey("r", modifierFlags: .command)
            try #require(app.webViews.firstMatch.staticTexts["Ready to count"].waitForExistence(timeout: 10))
            app.typeKey("j", modifierFlags: [.command, .option])
            try togglePrivacy(in: app)
            try reveal(extra, in: app)
            #expect(extra.value as? Int == 1)
            extra.click()
            #expect(extra.value as? Int == 0)
            #expect(fingerprint.value as? Int == 1)
            try #require(
                app.staticTexts["Reload to apply changes. These choices last for this session."].waitForExistence(
                    timeout: 4))
            app.typeKey(.escape, modifierFlags: [])
            try #require(app.popovers.firstMatch.waitForNonExistence(timeout: 3))
            app.buttons["siteInfo"].click()
            try #require(app.staticTexts["Some protections are off"].firstMatch.waitForExistence(timeout: 4))
            #expect(!extra.exists)
            try togglePrivacy(in: app)
            try reveal(extra, in: app)
            #expect(extra.value as? Int == 0)
            Attachment.record(app.popovers.firstMatch.screenshot().image, named: "Tracking choice \(appearance)")
            extra.click()
            #expect(extra.value as? Int == 1)
            try app.performAccessibilityAuditAtAnyScale()
        }

        @Test func sitePlayback() throws {
            let app = XCUIApplication.freshPlume()
            app.launchArguments += ["-uitest-permission", "YES"]
            app.launch()
            defer { app.terminate() }
            let deny = app.buttons["Don’t allow"]
            try #require(deny.waitForExistence(timeout: 8))
            deny.click()
            try #require(deny.waitForNonExistence(timeout: 4))
            try openDecisions(app)
            let autoplay = app.descendants(matching: .any)["site-autoplay"].firstMatch
            let popups = app.descendants(matching: .any)["site-popups"].firstMatch
            try reveal(autoplay, in: app)
            #expect(autoplay.value as? Int == 0)
            autoplay.click()
            try #require(app.staticTexts["Reload to apply autoplay changes."].waitForExistence(timeout: 4))
            try reveal(popups, in: app)
            popups.click()
            Attachment.record(app.popovers.firstMatch.screenshot().image, named: "Playback and pop-ups")
            app.typeKey(.escape, modifierFlags: [])
            try #require(popups.waitForNonExistence(timeout: 3))
            #expect(!app.buttons["Block this site’s pop-ups"].exists)
            try openDecisions(app)
            #expect(autoplay.value as? Int == 1)
            #expect(popups.value as? Int == 1)
            try reveal(popups, in: app)
            popups.click()
            #expect(popups.value as? Int == 0)
            try app.performAccessibilityAuditAtAnyScale()
        }
    #endif

    private func openDecisions(_ app: XCUIApplication) throws {
        let info = app.buttons["siteInfo"]
        try #require(info.waitForExistence(timeout: 5))
        #expect(!app.staticTexts["Embedded"].exists)
        #expect(!app.buttons["Reset site permissions"].exists)
        info.click()
        try #require(app.buttons["Reset site permissions"].waitForExistence(timeout: 5))
    }

    @Test(arguments: Appearance.allCases)
    func `A long embedded requester leaves the safe action available in a narrow window`(appearance: Appearance) throws
    {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-permission", "YES", "-uitest-long-requester", "YES"]
        app.launch()
        defer { app.terminate() }
        let deny = app.buttons["Don’t allow"]
        try #require(deny.waitForExistence(timeout: 6))
        let restoreSize = try app.sizeDocumentForAudit(narrow: true)
        defer { restoreSize() }
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.92)).hover()
        try #require(app.helpTags.firstMatch.waitForNonExistence(timeout: 3))
        #expect(deny.isHittable)
        Attachment.record(window.screenshot().image, named: "Narrow question, \(appearance)")
        #expect(app.displaysAuthority(String(repeating: "calls.", count: 22) + "birds.example"))
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        try #require(deny.waitForNonExistence(timeout: 4))
        try openDecisions(app)
        #expect(app.staticTexts.matching(identifier: "Blocked").count == 2)
        #expect(!app.staticTexts["Camera on"].exists)
    }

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
        try app.performAccessibilityAuditAtAnyScale()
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
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        try #require(app.buttons["Don’t allow"].waitForExistence(timeout: 8))
        app.typeKey(.escape, modifierFlags: [])
        try openDecisions(app)
        app.typeKey(.escape, modifierFlags: [])
        app.menuBars.menuBarItems["Window"].click()
        app.menuItems["Location Access"].click()
        let inspector = app.windows["Privacy"]
        try #require(inspector.textFields["locationSite"].waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        try #require(inspector.waitForNonExistence(timeout: 5))
        try openDecisions(app)
        let duration = app.staticTexts["Until reset"]
        try #require(duration.waitForExistence(timeout: 5))
        #expect(app.staticTexts["Location"].exists)
        #expect(!app.staticTexts["Location allowed"].exists)
        let image = app.windows.firstMatch.screenshot()
        // The window center is the ink of “Saved page” in this fixture.
        #expect(appearance.matches(image, sampleLeadingPadding: true))
        let panel = app.popovers.firstMatch.screenshot()
        #expect(appearance.matches(panel, sampleLeadingPadding: true))
        Attachment.record(panel.image, named: "Restored site controls, \(appearance)")
        Attachment.record(image.image, named: "Location restored, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.buttons["Reset site permissions"].click()
        #expect(duration.waitForNonExistence(timeout: 5))
        #expect(app.staticTexts["Saved page"].exists)
    }

    @available(macOS 27, *)
    @Test func `A quit warning is reachable with only Settings visible`() throws {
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
        let inspector = app.windows["Privacy"]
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
        let window = app.windows["Privacy"]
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
        // The lookup grows after submitting. Include the full result and action in the capture.
        for _ in 0..<5 where !window.frame.contains(remove.frame) || !remove.isHittable {
            window.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -120)
        }
        try #require(window.frame.contains(remove.frame) && remove.isHittable)
        let picture = window.screenshot()
        #expect(appearance.matches(picture))
        Attachment.record(picture.image, named: "Location lookup, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        remove.click()
        #expect(window.staticTexts["No remembered location access for this site."].waitForExistence(timeout: 5))
        #expect(!remove.exists)
    }

    @Test(arguments: Appearance.allCases)
    func `Location grants can be ended from the trusted controls`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-permission", "-uitest-location"]
        app.launch()
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        let duration = app.descendants(matching: .any)["locationDuration"]
        try #require(duration.waitForExistence(timeout: 8))
        #expect(app.buttons["Deny"].exists)
        #expect(
            app.staticTexts[
                "You can stop sharing at any time in the site’s controls. The page stays open."
            ].exists)
        #expect(!app.staticTexts["Location allowed"].exists)
        #expect(app.staticTexts["birds.example"].exists)
        let prompt = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(prompt))
        Attachment.record(prompt.image, named: "Location question, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        duration.click()
        try #require(app.menuItems["Allow This Time Only"].waitForExistence(timeout: 3))
        #expect(app.menuItems["Allow for a Day"].exists)
        #expect(app.menuItems["Allow Forever"].exists)
        #expect(!app.staticTexts["Location allowed"].exists)
        app.typeKey(.escape, modifierFlags: [])
        try #require(app.menuItems["Allow Forever"].waitForNonExistence(timeout: 3))
        #expect(duration.exists)
        #expect(!app.staticTexts["Location allowed"].exists)
        if appearance == .light {
            app.typeKey("a", modifierFlags: [.command, .shift])
        } else {
            duration.click()
            app.menuItems["Allow Forever"].click()
        }
        try openDecisions(app)
        if appearance == .dark { try #require(app.staticTexts["Until reset"].waitForExistence(timeout: 5)) }
        let active = app.staticTexts["Location allowed"]
        try #require(active.waitForExistence(timeout: 5))
        let granted = app.windows.firstMatch.screenshot()
        // The fixture centers “Saved page” under the site controls.
        #expect(appearance.matches(granted, sampleLeadingPadding: true))
        let details = app.popovers.firstMatch.screenshot()
        #expect(appearance.matches(details, sampleLeadingPadding: true))
        Attachment.record(details.image, named: "Granted permissions, \(appearance)")
        Attachment.record(granted.image, named: "Location answer, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        let content = app.staticTexts["Saved page"]
        try #require(content.exists)
        app.buttons["Reset site permissions"].click()
        #expect(active.waitForNonExistence(timeout: 5))
        #expect(!app.staticTexts["Until reset"].exists)
        // A site may need the location only to sign in, so ending it leaves the page alone.
        #expect(content.exists)
        #expect(!app.staticTexts["recoveryHeading"].exists)
        app.typeKey(.escape, modifierFlags: [])
        try #require(app.buttons["Reset site permissions"].waitForNonExistence(timeout: 5))
        let ended = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(ended, sampleLeadingPadding: true))
        Attachment.record(ended.image, named: "Location ended, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        #expect(content.exists)
        #expect(!active.exists)
        #expect(!duration.exists)
    }

    @available(macOS 27, *)
    @Test("Link cleaning can pause on one simulated site and clearing requires confirmation")
    func linkPrivacy() throws {
        let app = XCUIApplication.freshPlume()
        app.launchArguments += ["-uitest-scripts", "YES"]
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.staticTexts["Ready to count"].waitForExistence(timeout: 10))
        app.typeKey("j", modifierFlags: [.command, .option])
        try togglePrivacy(in: app)
        let hardened = app.descendants(matching: .any)["hardened"].firstMatch
        try reveal(hardened, in: app)
        hardened.click()
        #expect(app.staticTexts["Reload to apply changes. These choices last for this session."].firstMatch.exists)
        let toggle = app.descendants(matching: .any)["cleanLinks"].firstMatch
        try reveal(toggle, in: app)
        let previous = String(describing: toggle.value)
        toggle.click()
        #expect(String(describing: toggle.value) != previous)
        let clear = app.buttons[Self.clearSpace]
        try reveal(clear, in: app)
        clear.click()
        try #require(app.buttons["Clear data"].waitForExistence(timeout: 3))
        try reveal(app.buttons["Cancel"], in: app)
        app.buttons["Cancel"].click()
        #expect(!app.buttons["Clear data"].exists)
        try reveal(clear, in: app)
        clear.click()
        try #require(app.buttons["Clear data"].waitForExistence(timeout: 3))
        try togglePrivacy(in: app)
        try #require(app.buttons["Clear data"].waitForNonExistence(timeout: 3))
        try togglePrivacy(in: app)
        try reveal(clear, in: app)
        #expect(!app.buttons["Clear data"].exists)
        app.typeKey(.escape, modifierFlags: [])
        #expect(toggle.waitForNonExistence(timeout: 3))
    }

    @Test("Site details open before the verified document finishes", arguments: Appearance.allCases)
    func loadingSiteInformation(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-site-details-loading"]
        app.launch()
        defer { app.terminate() }
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        let stop = app.buttons["Stop"]
        try #require(stop.waitForExistence(timeout: 5))
        let info = app.buttons["siteInfo"]
        try #require(info.waitForExistence(timeout: 5))
        info.click()
        let done = app.buttons["Done"].firstMatch
        try #require(done.waitForExistence(timeout: 4))
        let encrypted = app.popovers.firstMatch.disclosureTriangles["Encrypted connection"].firstMatch
        try #require(encrypted.waitForExistence(timeout: 4))
        let subject = app.popovers.firstMatch.descendants(matching: .any)
            .matching(
                NSPredicate(
                    format: "label == %@ OR value == %@", "Offline test certificate", "Offline test certificate")
            )
            .firstMatch
        try #require(subject.waitForExistence(timeout: 4))
        #expect(subject.isHittable)
        #expect(!app.buttons["Block JavaScript"].exists)
        #expect(!app.buttons["Reset site permissions"].exists)
        #expect(!app.buttons["Zoom In"].exists)
        #expect(!app.buttons[Self.clearSite].exists)
        Attachment.record(app.popovers.firstMatch.screenshot().image, named: "Loading site information, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        try #require(done.waitForNonExistence(timeout: 4))
        #expect(stop.exists)
        app.typeKey("j", modifierFlags: [.command, .option])
        try #require(done.waitForExistence(timeout: 4))
        app.typeKey(.escape, modifierFlags: [])
        try #require(done.waitForNonExistence(timeout: 4))
        stop.click()
        try #require(stop.waitForNonExistence(timeout: 4))
        info.click()
        #expect(app.popovers.firstMatch.buttons["Block JavaScript"].waitForExistence(timeout: 4))
    }

    @Test("The address control opens site settings and Escape dismisses the card", arguments: Appearance.allCases)
    func siteInformation(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-scripts", "YES"]
        app.launch()
        defer { app.terminate() }
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        try #require(app.webViews.firstMatch.staticTexts["Ready to count"].waitForExistence(timeout: 10))
        let info = app.buttons["siteInfo"]
        try #require(info.waitForExistence(timeout: 4))
        info.click()
        let done = app.buttons["Done"].firstMatch
        try #require(done.waitForExistence(timeout: 4))
        #expect(app.buttons["Block JavaScript"].exists)
        #expect(!app.buttons[Self.clearSite].exists)
        #expect(!app.descendants(matching: .any)["extra-tracking"].firstMatch.exists)
        Attachment.record(app.popovers.firstMatch.screenshot().image, named: "Site panel, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        try togglePrivacy(in: app)
        let clear = app.buttons[Self.clearSite]
        try #require(clear.waitForExistence(timeout: 4))
        #expect(!clear.isEnabled)
        #if PLUME_STORE
            // Only private WebKit switches could do these.
            for name in ["extra-tracking", "fingerprinting", "adaptivePages", "adaptiveSite"] {
                #expect(!app.descendants(matching: .any)[name].firstMatch.exists, "The panel has \(name)")
            }
        #endif
        app.typeKey(.escape, modifierFlags: [])
        #expect(done.waitForNonExistence(timeout: 4))
        app.typeKey("s", modifierFlags: .command)
        try #require(info.waitForNonExistence(timeout: 4))
        app.typeKey("j", modifierFlags: [.command, .option])
        try #require(done.waitForExistence(timeout: 4))
        app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.85)).click()
        #expect(done.waitForNonExistence(timeout: 4))
        try #require(info.waitForNonExistence(timeout: 4))

        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: 9, dy: 0)).hover()
        try #require(info.wait(for: \.isHittable, toEqual: true, timeout: 4))
        info.click()
        try #require(done.waitForExistence(timeout: 4))
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.85)).hover()
        try #require(done.isHittable && info.exists)
        app.typeKey(.escape, modifierFlags: [])
        try #require(done.waitForNonExistence(timeout: 4))
        #expect(info.waitForNonExistence(timeout: 4))
    }

    #if !PLUME_STORE
        @available(macOS 27.3, *)
        @Test("An exception can be changed independently from the space appearance", arguments: Appearance.allCases)
        func siteAppearance(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-scripts", "YES"]
            app.launch()
            defer { app.terminate() }
            try #require(app.webViews.firstMatch.staticTexts["Ready to count"].waitForExistence(timeout: 10))
            app.typeKey("j", modifierFlags: [.command, .option])
            let master = app.descendants(matching: .any)["adaptivePages"].firstMatch
            let site = app.descendants(matching: .any)["adaptiveSite"].firstMatch
            // Off until chosen, since it slows pages down.
            try #require(master.waitForExistence(timeout: 5))
            #expect(!site.exists)
            try reveal(master, in: app)
            master.click()
            try #require(site.waitForExistence(timeout: 5))
            try reveal(site, in: app)
            let initial = String(describing: site.value)
            site.click()
            #expect(String(describing: site.value) != initial)
            try reveal(master, in: app)
            master.click()
            #expect(site.waitForNonExistence(timeout: 3))
            try reveal(master, in: app)
            master.click()
            try #require(site.waitForExistence(timeout: 3))
            #expect(String(describing: site.value) != initial)

            // Settings shows the same choice for the space.
            app.typeKey(.escape, modifierFlags: [])
            app.typeKey(",", modifierFlags: .command)
            app.buttons["Privacy"].firstMatch.click()
            let settings = app.windows["Privacy"]
            try #require(settings.waitForExistence(timeout: 5))
            let all = settings.descendants(matching: .any)["adaptAllPages"].firstMatch
            for _ in 0..<6 where !all.isHittable { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -200) }
            #expect((all.value as? Int) == 1 || (all.value as? String) == "1")
            let scroll = settings.scrollViews.firstMatch
            scroll.scroll(byDeltaX: 0, deltaY: -160)
            Attachment.record(settings.screenshot().image, named: "Dark pages \(appearance)")
            app.separateWindowsForAudit()
            try app.performAccessibilityAuditAtAnyScale { app.isClipped($0, in: scroll) }
            all.click()
            #expect((all.value as? Int) == 0 || (all.value as? String) == "0")
        }
    #endif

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
    func `The site panel offers the app of the website`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-scripts", "-uitest-site-app"]
        app.launch()
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        try #require(app.webViews.firstMatch.staticTexts["Ready to count"].waitForExistence(timeout: 10))
        #expect(!app.buttons["openInApp"].exists)
        app.typeKey("j", modifierFlags: [.command, .option])
        let open = app.buttons["openInApp"]
        try reveal(open, in: app)
        #expect(open.label == "Open in Birdhouse")
        #expect(app.staticTexts["com.example.birdhouse · EXAMPLE123"].exists)
        let picture = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(picture, sampleLeadingPadding: true))
        Attachment.record(picture.image, named: "App of the website, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        open.click()
        try #require(open.waitForNonExistence(timeout: 5))
        #expect(app.webViews.firstMatch.staticTexts["Ready to count"].exists)
    }

    @Test(arguments: Appearance.allCases)
    func `A temporary script block survives reload and cancelled quit`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-scripts", "-uitest-script-save-failure", "-uitest-transfers"]
        app.launch()
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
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
        try app.performAccessibilityAuditAtAnyScale()
        // Two pretend transfers are on their way, so the button is there to hide.
        let downloads = app.buttons["Downloads"].firstMatch
        try #require(downloads.waitForExistence(timeout: 5))
        let transfers = (downloads.label, downloads.value as? String)
        app.typeKey("q", modifierFlags: .command)
        let quit = app.buttons["Quit Without Saving"]
        try #require(quit.waitForExistence(timeout: 5))
        #expect(!app.buttons["tab-1"].exists)
        #expect(!app.buttons["Downloads"].exists)
        #expect(!app.buttons["New tab"].exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Quit warning, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.buttons["Cancel"].click()
        try #require(quit.waitForNonExistence(timeout: 5))
        try #require(app.buttons["tab-1"].waitForExistence(timeout: 5))
        try #require(downloads.waitForExistence(timeout: 5))
        #expect(
            (downloads.label, downloads.value as? String) == transfers, "Cancelling must leave the transfers alone.")
        #expect(app.buttons["New tab"].exists)
        try #require(notice.waitForExistence(timeout: 5))
        let retry = app.buttons["Retry Save"]
        try reveal(retry, in: app)
        retry.click()
        try #require(notice.waitForNonExistence(timeout: 5))
        #expect(app.buttons["Allow JavaScript"].exists)
        #expect(!web.buttons["Count a bird"].isEnabled)
    }

    @Test(arguments: Appearance.allCases)
    func `A site choice changes the next loaded page`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-scripts")
        app.launch()
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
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
        try app.performAccessibilityAuditAtAnyScale()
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
        try app.performAccessibilityAuditAtAnyScale()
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
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        let question = app.buttons["Allow"]
        try #require(question.waitForExistence(timeout: 6))
        #expect(app.staticTexts["calls.example"].exists)
        #expect(app.staticTexts["Embedded in birds.example"].exists)
        // The pointer can rest where the last case left it, and a help tag would cover the text.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)).hover()
        #expect(app.helpTags.firstMatch.waitForNonExistence(timeout: 4))
        let permissionPicture = app.windows.firstMatch.screenshot()
        #expect(appearance.matches(permissionPicture))
        Attachment.record(permissionPicture.image, named: "Permission, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        if appearance == .light {
            app.typeKey("a", modifierFlags: [.command, .shift])
        } else {
            app.typeKey(.escape, modifierFlags: [])
        }
        try openDecisions(app)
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
        // The centered document label crosses the sample on a narrow window.
        // Check both the browser and the native permission surface.
        #expect(appearance.matches(decisionPicture, sampleLeadingPadding: true))
        let panel = app.popovers.firstMatch.screenshot()
        #expect(appearance.matches(panel, sampleLeadingPadding: true))
        Attachment.record(panel.image, named: "Permission decisions, \(appearance)")
        Attachment.record(decisionPicture.image, named: "Decision, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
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
        try app.performAccessibilityAuditAtAnyScale()
        reset.click()
        #expect(allow.waitForNonExistence(timeout: 4))
        #expect(!camera.exists)
    }

    @Test(arguments: Appearance.allCases)
    func httpSettings(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        app.typeKey("w", modifierFlags: .command)
        try #require(app.webViews.firstMatch.waitForNonExistence(timeout: 5))
        app.typeKey(",", modifierFlags: .command)
        app.buttons["Privacy"].firstMatch.click()
        let pane = app.windows["Privacy"]
        try #require(pane.waitForExistence(timeout: 6))
        let browser = pane.descendants(matching: .any)["Browser"].firstMatch
        try #require(browser.waitForExistence(timeout: 4))
        browser.click()
        #if !PLUME_STORE
            let storage = pane.checkBoxes["Temporary Chromium storage"].firstMatch
            try #require(storage.waitForExistence(timeout: 4))
            #expect(pane.checkBoxes["Google Safe Browsing in Chromium"].exists)
            Attachment.record(pane.screenshot().image, named: "Chromium privacy \(appearance)")
        #endif
        let content = pane.scrollViews.firstMatch
        try app.performAccessibilityAuditAtAnyScale { app.isClipped($0, in: content) }
        pane.descendants(matching: .any)["Sites"].firstMatch.click()
        #if !PLUME_STORE
            try #require(storage.waitForNonExistence(timeout: 4))
        #endif
        let field = pane.textFields["httpExceptionInput"]
        let review = pane.buttons["addHTTPException"]
        let confirm = app.buttons["Add Exception"].firstMatch
        let remove = pane.buttons["removeHTTPException"].firstMatch
        let scroll = pane.scrollViews.firstMatch
        for _ in 0..<6 where !field.isHittable {
            scroll.scroll(byDeltaX: 0, deltaY: -200)
        }
        try #require(field.isHittable)
        #expect(!review.isEnabled)
        field.click()
        field.typeText("10.0.0.1")
        field.typeKey(":", modifierFlags: [])
        field.typeText("8080")
        try #require(field.value as? String == "10.0.0.1:8080")
        app.typeKey(.return, modifierFlags: [])
        try #require(confirm.waitForExistence(timeout: 4))
        app.typeKey(.escape, modifierFlags: [])
        try #require(confirm.waitForNonExistence(timeout: 4))
        #expect(!remove.exists)
        review.click()
        try #require(confirm.waitForExistence(timeout: 4))
        confirm.click()
        try #require(remove.waitForExistence(timeout: 4))
        #expect(pane.staticTexts["10.0.0.1:8080"].exists)
        Attachment.record(pane.screenshot().image, named: "Exceptions \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        remove.click()
        #expect(remove.waitForNonExistence(timeout: 4))
        // A remembered HTML file can be forgotten here, in both versions.
        #expect(pane.staticTexts["No remembered files or projects in this space."].exists)
    }

    #if !PLUME_STORE
        /// Adds, rejects, changes and removes a site engine rule with the keyboard and pointer.
        @Test(arguments: Appearance.allCases)
        func engineRuleSettings(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launch()
            defer { app.terminate() }
            try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
            app.typeKey("w", modifierFlags: .command)
            try #require(app.webViews.firstMatch.waitForNonExistence(timeout: 5))
            app.menuBars.menuBarItems["Window"].click()
            app.menuItems["Proxy & Kill Switch"].firstMatch.click()
            let pane = app.windows["Privacy"]
            try #require(pane.waitForExistence(timeout: 6))
            let browser = pane.descendants(matching: .any)["Browser"].firstMatch
            try #require(browser.waitForExistence(timeout: 4))
            browser.click()
            let field = pane.textFields["engineRuleInput"]
            let add = pane.buttons["addEngineRule"]
            let empty = pane.staticTexts["engineRulesEmpty"]
            let remove = pane.buttons["removeEngineRule"].firstMatch
            let scroll = pane.scrollViews.firstMatch
            try #require(field.waitForExistence(timeout: 4))
            for _ in 0..<6 where !field.isHittable {
                scroll.scroll(byDeltaX: 0, deltaY: -200)
            }
            try #require(field.isHittable)
            #expect(empty.exists)
            #expect(!add.isEnabled)
            field.click()
            field.enter("https://user:pw@example.com")
            app.typeKey(.return, modifierFlags: [])
            let hint = pane.staticTexts.matching(
                NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", "Enter a site", "Enter a site")
            ).firstMatch
            try #require(hint.waitForExistence(timeout: 3))
            #expect(!remove.exists)
            field.typeKey("a", modifierFlags: .command)
            field.enter("https://Docs.Tidal.example/notes?id=1")
            app.typeKey(.return, modifierFlags: [])
            try #require(remove.waitForExistence(timeout: 4))
            #expect(pane.staticTexts["docs.tidal.example"].exists)
            #expect(!empty.exists)
            #expect(field.value as? String != "https://Docs.Tidal.example/notes?id=1")
            field.click()
            field.enter("tidal.example")
            add.click()
            try #require(pane.staticTexts["tidal.example"].waitForExistence(timeout: 4))
            #expect(pane.buttons.matching(identifier: "removeEngineRule").count == 2)
            let choice = pane.buttons.matching(identifier: "engineRuleChoice").firstMatch
            try #require(choice.exists)
            // Bring the last row into view in small steps so the audit can sample every row.
            let last = pane.buttons.matching(identifier: "removeEngineRule").element(boundBy: 1)
            for _ in 0..<8 where !last.isHittable {
                scroll.scroll(byDeltaX: 0, deltaY: -40)
            }
            try #require(choice.isHittable && last.isHittable && field.isHittable)
            // Rest the pointer on the field, away from a site name's tooltip, before sampling the screen.
            field.hover()
            Attachment.record(pane.screenshot().image, named: "Engine rules \(appearance)")
            try app.performAccessibilityAuditAtAnyScale { app.isClipped($0, in: scroll) }
            choice.click()
            // The Page menu has a WebKit item too, so choose from the menu this button opened.
            let webKit = pane.menus.menuItems["WebKit"].firstMatch
            try #require(webKit.waitForExistence(timeout: 3))
            webKit.click()
            #expect(choice.value as? String == "WebKit")
            for _ in 0..<3 where remove.exists {
                remove.click()
                _ = remove.waitForNonExistence(timeout: 1)
            }
            #expect(empty.waitForExistence(timeout: 4))
        }

        @Test(arguments: Appearance.allCases)
        func proxySettings(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-proxy", "YES"]
            app.launch()
            defer { app.terminate() }
            try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
            app.typeKey("w", modifierFlags: .command)
            try #require(app.webViews.firstMatch.waitForNonExistence(timeout: 5))
            app.menuBars.menuBarItems["Window"].click()
            let menuItem = app.menuItems["Proxy & Kill Switch"].firstMatch
            try #require(menuItem.waitForExistence(timeout: 4))
            menuItem.click()
            let privacyWindow = app.windows["Privacy"]
            try #require(privacyWindow.waitForExistence(timeout: 6))
            try #require(privacyWindow.staticTexts["Proxy & Hard Kill Switch"].waitForExistence(timeout: 4))

            let scroll = privacyWindow.scrollViews.firstMatch
            let serversToggle = privacyWindow.disclosureTriangles["Proxy servers"].firstMatch
            try #require(serversToggle.waitForExistence(timeout: 4))
            for _ in 0..<4 where !serversToggle.isHittable {
                scroll.scroll(byDeltaX: 0, deltaY: -120)
            }
            serversToggle.click()
            try #require(privacyWindow.staticTexts["Corp Proxy"].waitForExistence(timeout: 4))

            let nameField = privacyWindow.textFields["proxyServerName"].firstMatch
            let addressField = privacyWindow.textFields["proxyServerAddress"].firstMatch
            try #require(nameField.waitForExistence(timeout: 4))
            for _ in 0..<4 where !addressField.isHittable {
                scroll.scroll(byDeltaX: 0, deltaY: -120)
            }
            nameField.click()
            nameField.enter("Lab Proxy")
            addressField.click()
            addressField.enter("127.0.0.1:8888")
            try #require(addressField.value as? String == "127.0.0.1:8888")
            privacyWindow.buttons["addProxyServer"].firstMatch.click()
            try #require(privacyWindow.staticTexts["Lab Proxy"].waitForExistence(timeout: 4))
            serversToggle.click()

            let rulesToggle = privacyWindow.disclosureTriangles["Routing & kill-switch rules"].firstMatch
            try #require(rulesToggle.waitForExistence(timeout: 4))
            for _ in 0..<4 where !rulesToggle.isHittable {
                scroll.scroll(byDeltaX: 0, deltaY: -120)
            }
            rulesToggle.click()
            let patternField = privacyWindow.textFields["proxyRulePatternInput"].firstMatch
            try #require(patternField.waitForExistence(timeout: 4))
            for _ in 0..<4 where !patternField.isHittable {
                scroll.scroll(byDeltaX: 0, deltaY: -120)
            }
            patternField.click()
            patternField.enter(".internal, 192.0.2.0")
            patternField.typeKey("/", modifierFlags: [])
            patternField.typeText("24")
            let addRules = privacyWindow.buttons["addProxyRules"].firstMatch
            for _ in 0..<4 where !addRules.isHittable {
                scroll.scroll(byDeltaX: 0, deltaY: -120)
            }
            addRules.click()
            try #require(privacyWindow.staticTexts[".internal"].waitForExistence(timeout: 4))
            #expect(privacyWindow.staticTexts["192.0.2.0/24"].exists)
            rulesToggle.click()

            let killToggle = privacyWindow.descendants(matching: .any)["manualKillSwitchToggle"].firstMatch
            try #require(killToggle.waitForExistence(timeout: 4))
            for _ in 0..<6 where !killToggle.isHittable {
                scroll.scroll(byDeltaX: 0, deltaY: 200)
            }
            killToggle.click()
            try #require(privacyWindow.staticTexts["Kill Switch Armed · Zero Traffic Out"].waitForExistence(timeout: 4))
            try #require(killToggle.isHittable)
            Attachment.record(privacyWindow.screenshot().image, named: "Proxy settings, \(appearance)")
            try app.performAccessibilityAuditAtAnyScale()
            killToggle.click()
            try #require(privacyWindow.staticTexts["Proxy & Hard Kill Switch"].waitForExistence(timeout: 4))
        }

        @Test(arguments: [false, true], [false, true])
        func proxyRetryFromStart(automatic: Bool, chromium: Bool) async throws {
            let app = XCUIApplication.freshPlume(article: false)
            // The native backdrop fixture substitutes HTML before WebKit reaches the proxy delegate.
            app.launchArguments = [
                "-ApplePersistenceIgnoreState", "YES", "-uitest-start", "YES", "-uitest-page-failure", "YES",
                "-uitest-proxy-return", "YES",
            ]
            if !automatic { app.launchArguments += ["-uitest-stays-offline", "YES"] }
            if chromium { app.launchArguments += ["-uitest-proxy-cef", "YES"] }
            app.launch()
            defer { app.terminate() }
            // A previous window can be closed at launch. Exercise the ordinary New Window route too.
            if !app.windows.firstMatch.waitForExistence(timeout: 3) {
                app.typeKey("n", modifierFlags: .command)
            }
            let search = app.textFields["startSearch"]
            try #require(search.waitForExistence(timeout: 8))
            app.typeKey("l", modifierFlags: .command)
            app.typeText("tidewater.example")
            try #require(search.value as? String == "tidewater.example")
            app.typeKey(.return, modifierFlags: [])
            let retry = app.buttons["Try again"].firstMatch
            try #require(retry.waitForExistence(timeout: 10))
            if !automatic { retry.click() }
            if chromium {
                let page = app.descendants(matching: .any)["chromiumDocument"].firstMatch
                try #require(page.waitForExistence(timeout: 12))
                for _ in 0..<100 where page.value as? String != "Tidal pools" {
                    try await Task.sleep(for: .milliseconds(100))
                }
                #expect(page.value as? String == "Tidal pools")
            } else {
                let title = app.webViews.firstMatch.staticTexts["Winter in the tide pools"]
                try #require(title.waitForExistence(timeout: 12))
            }
            #expect(!search.exists)
        }

        @Test(arguments: Appearance.allCases)
        func proxyKillSwitchRecovery(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-page-failure", "YES", "-uitest-proxyBlocked", "YES"]
            app.launch()
            defer { app.terminate() }
            try #require(app.staticTexts["Blocked by Proxy Kill Switch."].waitForExistence(timeout: 8))
            #expect(
                app.staticTexts[
                    "Plume blocked this request under your proxy rules. Check the proxy settings and try again."
                ].exists)
            let openSettings = app.buttons["recoveryProxySettings"]
            try #require(openSettings.waitForExistence(timeout: 4))
            let picture = app.windows.firstMatch.screenshot()
            #expect(appearance.matches(picture))
            Attachment.record(picture.image, named: "Proxy kill switch recovery, \(appearance)")
            try app.performAccessibilityAuditAtAnyScale()
            openSettings.click()
            try #require(app.windows["Privacy"].waitForExistence(timeout: 6))
        }
    #endif
}
