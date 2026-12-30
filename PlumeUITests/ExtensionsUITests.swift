import Testing
import XCUIAutomation

/// Opens extension controls in an isolated browser with no provider access.
@MainActor struct ExtensionsUITests {
    @Test(arguments: Appearance.allCases)
    func `Temporary browsing cannot install extensions`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.waitForExistence(timeout: 8))
        app.menuBars.menuBarItems["Window"].click()
        app.menuItems["Extensions"].firstMatch.click()
        let notice = app.staticTexts["Extensions need an ordinary space with local storage."].firstMatch
        try #require(notice.waitForExistence(timeout: 5))
        #expect(!app.buttons["Review access"].firstMatch.exists)
        #expect(!app.buttons["Allow in this space"].firstMatch.exists)
        app.separateWindowsForAudit()
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Extensions window, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey("w", modifierFlags: .command)
        #expect(notice.waitForNonExistence(timeout: 4))
    }

    #if !PLUME_STORE
        @Test(arguments: Appearance.allCases)
        func `A Chrome extension is reviewed before it is added`(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance, article: false)
            app.launchArguments += ["-preview-extensions", "YES", "-preview-install", "YES"]
            app.launch()
            defer { app.terminate() }
            let add = app.buttons["Add Extension"].firstMatch
            try #require(add.waitUntilReady(timeout: 8))
            #expect(app.staticTexts["Add “Moss Notes”?"].exists)
            #expect(app.staticTexts["https://garden.example/*"].exists)
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Chrome install, \(appearance)")
            try app.performAccessibilityAuditAtAnyScale()
            app.typeKey(.escape, modifierFlags: [])
            #expect(add.waitForNonExistence(timeout: 4))
        }

        @Test(arguments: Appearance.allCases)
        func `Installed Chrome extensions are listed beside Safari extensions`(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance, article: false)
            app.launchArguments += ["-preview-extensions", "YES"]
            app.launch()
            defer { app.terminate() }
            try #require(app.staticTexts["Fern Shade"].firstMatch.waitForExistence(timeout: 8))
            #expect(app.staticTexts["Garden Filter"].firstMatch.exists)
            #expect(app.buttons["openChromeStore"].firstMatch.exists)
            #expect(app.buttons["Remove…"].firstMatch.exists)
            #expect(app.switches["“Fern Shade” on"].firstMatch.value as? Int == 1)
            for name in ["Keyboard shortcuts", "Access"] {
                let triangle = app.disclosureTriangles[name].firstMatch
                triangle.click()
            }
            let keys = app.buttons["Activate the extension"].firstMatch
            #expect(keys.waitForExistence(timeout: 4))
            // The audit reads pixels, so the opened sections have to be in view.
            let scroll = app.scrollViews.firstMatch
            for _ in 0..<8 { scroll.scroll(byDeltaX: 0, deltaY: -120) }
            #expect(scroll.frame.contains(keys.frame))
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Chrome list, \(appearance)")
            try app.performAccessibilityAuditAtAnyScale { app.isClipped($0, in: scroll) }
        }

        /// Neither the switch alone nor a stray Return may allow scripts that no store has checked.
        @Test(arguments: Appearance.allCases)
        func `User scripts stay off without a confirmed warning`(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance, article: false)
            app.launchArguments += ["-preview-extensions", "YES"]
            app.launch()
            defer { app.terminate() }
            let scripts = app.descendants(matching: .any)["allowUserScripts"].firstMatch
            try #require(scripts.waitForExistence(timeout: 8))
            // Anything but a readable 0 or 1 is no answer, and must not count as off.
            #expect(try #require(scripts.value as? Int) == 0)
            for key in [XCUIKeyboardKey.return, .escape] {
                scripts.click()
                let allow = app.buttons["Allow User Scripts"].firstMatch
                try #require(allow.waitForExistence(timeout: 4))
                if key == .return {
                    Attachment.record(
                        app.windows.firstMatch.screenshot().image, named: "Scripts warning, \(appearance)")
                }
                app.typeKey(key, modifierFlags: [])
                // Return may leave the warning open, because nothing in it is the default. It must never agree.
                let closed = allow.waitForNonExistence(timeout: 2)
                #expect(closed || key == .return, "Escape left the warning open.")
                if !closed { app.typeKey(.escape, modifierFlags: []) }
                try #require(allow.waitForNonExistence(timeout: 4))
                #expect(try #require(scripts.value as? Int) == 0)
            }
            // The same button works when a person really agrees, so the refusals above mean something.
            scripts.click()
            let allow = app.buttons["Allow User Scripts"].firstMatch
            try #require(allow.waitUntilReady())
            allow.click()
            #expect(allow.waitForNonExistence(timeout: 4))
            #expect(scripts.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            let on = NSPredicate(format: "identifier == 'allowUserScripts' AND value == 1")
            #expect(app.descendants(matching: .any).matching(on).firstMatch.waitForExistence(timeout: 5))
        }

        @Test(arguments: Appearance.allCases)
        func `A request for more access names all of it and refuses by default`(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance, article: false)
            app.launchArguments += ["-preview-extensions", "YES", "-preview-access", "YES"]
            app.launch()
            defer { app.terminate() }
            let allow = app.buttons["Allow and Reload"].firstMatch
            try #require(allow.waitUntilReady(timeout: 8))
            #expect(app.staticTexts["https://garden.example/*"].exists)
            #expect(app.staticTexts["Show notifications"].exists)
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Chrome access, \(appearance)")
            try app.performAccessibilityAuditAtAnyScale()
            app.typeKey(.return, modifierFlags: [])
            #expect(!app.staticTexts["Allowed"].exists)
            app.typeKey(.escape, modifierFlags: [])
            #expect(app.staticTexts["Refused"].waitForExistence(timeout: 4))
        }
    #endif
}
