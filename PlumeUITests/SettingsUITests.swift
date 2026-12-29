import Foundation
import Testing
import XCUIAutomation

/// Exercises the menu bar and keyboard preferences with an offline article.
@MainActor struct SettingsUITests {
    @Test(arguments: Appearance.allCases)
    func hardenedBrowsing(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.waitForExistence(timeout: 10))
        app.typeKey(",", modifierFlags: .command)
        let window = app.windows["com_apple_SwiftUI_Settings_window"]
        try #require(window.waitForExistence(timeout: 5))
        window.toolbars.firstMatch.buttons["Privacy"].click()
        let controls = window.descendants(matching: .any)
        guard #available(macOS 26.4, *) else {
            // Earlier systems have no such protection, so Plume offers none and keeps its other privacy choices.
            try #require(controls["website-privacy"].firstMatch.waitForExistence(timeout: 5))
            for name in ["hardenAll", "hardenSpace", "hardenPrivate"] { #expect(!controls[name].exists) }
            return
        }
        let all = controls["hardenAll"].firstMatch, space = controls["hardenSpace"].firstMatch
        let privateTabs = controls["hardenPrivate"].firstMatch
        try #require(privateTabs.waitForExistence(timeout: 5))
        #expect(all.value as? Int == 0 && space.value as? Int == 0)
        #expect(privateTabs.value as? Int == 1)
        space.click()
        privateTabs.click()
        all.click()
        #expect(!space.isEnabled && !privateTabs.isEnabled)
        #expect(privateTabs.value as? Int == 1)
        all.click()
        #expect(space.value as? Int == 1 && privateTabs.value as? Int == 0)
        app.separateWindowsForAudit()
        Attachment.record(window.screenshot().image, named: "Hardening \(appearance)")
        let scroll = window.scrollViews.firstMatch
        // macOS samples the desktop for text below the window. Audit each section while it is visible.
        try app.performAccessibilityAuditAtAnyScale { app.isClipped($0, in: scroll) }
        #if !PLUME_STORE
            scroll.scroll(byDeltaX: 0, deltaY: -300)
            try app.performAccessibilityAuditAtAnyScale { app.isClipped($0, in: scroll) }
        #endif
    }

    #if !PLUME_STORE
        /// Exercises opt-in, the copy preview and keyboard dismissal without touching the clipboard.
        @Test(arguments: Appearance.allCases)
        func assistantSettings(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            if appearance == .dark { app.launchArguments += ["-AppleLanguages", "(es)"] }
            app.launch()
            defer { app.terminate() }
            try #require(app.webViews.firstMatch.waitForExistence(timeout: 10))
            app.typeKey(",", modifierFlags: .command)
            let access = app.descendants(matching: .any)["assistantAccess"].firstMatch
            try #require(access.waitForExistence(timeout: 5))
            app.separateWindowsForAudit()
            let off = app.staticTexts["assistantOff"]
            let idle = app.staticTexts["assistantIdle"]
            if !off.exists { access.click() }
            try #require(off.waitForExistence(timeout: 3))
            access.click()
            defer { if idle.exists { access.click() } }
            try #require(idle.waitForExistence(timeout: 3))
            let setup = app.buttons["assistantSetup"]
            try #require(setup.waitForExistence(timeout: 3))
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "MCP Settings \(appearance)")
            try app.performAccessibilityAuditAtAnyScale()
            setup.click()
            let copy = app.buttons["copyAssistantSetup"]
            try #require(copy.waitForExistence(timeout: 3))
            #expect(copy.isEnabled)
            let client = app.descendants(matching: .any)["assistantClient"].firstMatch
            try #require(client.exists)
            if appearance == .dark {
                client.click()
                app.menuItems["Claude Desktop (Chat)"].firstMatch.click()
                try #require(
                    app.staticTexts.matching(
                        NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "mcpServers", "mcpServers")
                    ).firstMatch.waitForExistence(timeout: 3))
            }
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "MCP Setup \(appearance)")
            try app.performAccessibilityAuditAtAnyScale()
            app.typeKey(.escape, modifierFlags: [])
            try #require(copy.waitForNonExistence(timeout: 3))
            access.click()
            #expect(off.waitForExistence(timeout: 3))
        }
    #endif

    /// Checks the search control names and destination without submitting a query.
    @Test(arguments: Appearance.allCases)
    func searchSettings(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        if appearance == .dark { app.launchArguments += ["-AppleLanguages", "(es)"] }
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.waitForExistence(timeout: 10))
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["com_apple_SwiftUI_Settings_window"]
        try #require(settings.waitForExistence(timeout: 5))
        let hints = settings.staticTexts["searchShortcuts"].firstMatch
        try #require(hints.waitForExistence(timeout: 4))
        for _ in 0..<6 where !settings.frame.contains(hints.frame) {
            settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -140)
        }
        try #require(settings.frame.contains(hints.frame))
        for label in ["Google  ·  :g", "DuckDuckGo  ·  :d", "Brave Search  ·  :b"] {
            #expect(settings.radioButtons[label].firstMatch.exists)
        }
        #expect(settings.staticTexts["www.google.com"].firstMatch.exists)
        Attachment.record(settings.screenshot().image, named: "Search settings \(appearance)")
    }

    /// Downloads is the last section of General, after the assistant controls.
    @Test(arguments: Appearance.allCases)
    func `General ends with the download folder choice`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.waitForExistence(timeout: 10))
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["com_apple_SwiftUI_Settings_window"]
        try #require(settings.waitForExistence(timeout: 5))
        let folder = settings.descendants(matching: .any)["downloadFolder"].firstMatch
        let asks = settings.descendants(matching: .any)["downloadAsks"].firstMatch
        try #require(folder.waitForExistence(timeout: 5))
        for _ in 0..<10 where !settings.frame.contains(asks.frame) {
            settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -200)
        }
        try #require(settings.frame.contains(folder.frame) && settings.frame.contains(asks.frame))
        #expect(folder.frame.maxY < asks.frame.minY)
        #expect(asks.value as? Int == 0)
        Attachment.record(settings.screenshot().image, named: "Downloads settings \(appearance)")
        // Audit the Downloads section. Sections above it have their own tests.
        let top = folder.frame.minY - 32
        try app.performAccessibilityAuditAtAnyScale { issue in issue.element.map { $0.frame.maxY < top } ?? false }
    }

    /// The page is Plume’s own offline article here, so the test never contacts the website.
    @Test(arguments: Appearance.allCases, ["privacy", "support"])
    func `The links to the policy and to support open in a tab`(appearance: Appearance, page: String) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        if appearance == .dark { app.launchArguments += ["-AppleLanguages", "(es)"] }
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.waitForExistence(timeout: 10))
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["com_apple_SwiftUI_Settings_window"]
        try #require(settings.waitForExistence(timeout: 5))
        let policy = settings.links["website-privacy"].firstMatch, help = settings.links["website-support"].firstMatch
        try #require(policy.waitForExistence(timeout: 5))
        for _ in 0..<12 where !settings.frame.contains(help.frame) {
            settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -200)
        }
        try #require(settings.frame.contains(policy.frame) && settings.frame.contains(help.frame))
        #expect(policy.label == (appearance == .dark ? "Política de privacidad" : "Privacy Policy"))
        #expect(help.label == (appearance == .dark ? "Ayuda" : "Support"))
        #expect(policy.frame.maxY <= help.frame.minY)
        Attachment.record(settings.screenshot().image, named: "Website links \(appearance)")
        // Sections above have their own tests.
        let top = policy.frame.minY - 16
        try app.performAccessibilityAuditAtAnyScale { issue in issue.element.map { $0.frame.maxY < top } ?? false }
        (page == "privacy" ? policy : help).click()
        try #require(app.buttons["tab-2"].waitForExistence(timeout: 5))
        #expect(app.buttons["tab-2"].isSelected)
        #expect(app.displaysAuthority("colemacgrath.github.io"))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "\(page) tab \(appearance)")
        // Both links lead to the same site, so only the whole address tells them apart.
        app.typeKey("l", modifierFlags: .command)
        let address = app.textFields["address"].firstMatch
        try #require(address.waitForExistence(timeout: 5))
        let path = "colemacgrath.github.io/Plume/" + (appearance == .dark ? "es/" : "") + page
        #expect((address.value as? String)?.contains(path) == true, "\(address.value ?? "nothing")")
    }

    @Test(arguments: Appearance.allCases)
    func `Standard menus expose the browser commands`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        let groups = [
            ("File", ["New tab", "Close tab", "Share clean link", "Save Full Page as PDF…", "Print…"]),
            ("Edit", ["Undo Close Tab", "Redo Close Tab", "Find on page", "Next match", "Previous match"]),
            ("View", ["Zoom In", "Zoom Out", "Actual Size", "Hide Sidebar"]),
            ("Page", ["Edit address", "Back", "Forward", "Reload", "Stop", "Website JavaScript", "Full-screen video"]),
            ("Tabs", ["Focus tabs", "Pin tab", "Keep awake"]),
            ("Library", ["History", "Bookmarks", "Add bookmark"]),
            ("Window", ["Downloads", "Extensions"]),
        ]
        for (name, titles) in groups {
            app.menuBars.menuBarItems[name].click()
            for title in titles { #expect(app.menuItems[title].firstMatch.waitForExistence(timeout: 2)) }
            app.typeKey(.escape, modifierFlags: [])
        }
        app.typeKey(",", modifierFlags: .command)
        let toolbar = app.windows["General"].toolbars.firstMatch
        try #require(toolbar.waitForExistence(timeout: 5))
        for pane in ["General", "Spaces", "Extensions", "Links", "Privacy", "Shortcuts"] {
            #expect(toolbar.buttons[pane].exists)
        }
        toolbar.buttons["Shortcuts"].click()
        let sidebar = app.descendants(matching: .any)["sidebar"].firstMatch
        try #require(sidebar.waitForExistence(timeout: 4))
        sidebar.click()
        try #require(app.menuItems["⌃⌘S"].firstMatch.waitForExistence(timeout: 3))
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        app.typeKey("w", modifierFlags: .command)
        let address = app.textFields["address"]
        try #require(address.waitForExistence(timeout: 4))
        app.webViews.firstMatch.click()
        app.typeKey("s", modifierFlags: [.control, .command])
        try #require(address.waitForNonExistence(timeout: 4))
        app.typeKey("s", modifierFlags: [.control, .command])
        try #require(address.waitForExistence(timeout: 4))
        app.typeKey(",", modifierFlags: .command)
        let pin = app.descendants(matching: .any)["pin"].firstMatch
        try #require(pin.waitForExistence(timeout: 4))
        pin.click()
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        let reset = app.buttons["Restore Standard Shortcuts"]
        #expect(reset.isEnabled)
        reset.click()
        #expect(!reset.isEnabled)
        app.separateWindowsForAudit()
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Settings window, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey("w", modifierFlags: .command)
        app.typeKey(",", modifierFlags: .command)
        try #require(app.windows["Shortcuts"].waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        app.webViews.firstMatch.click()
        app.typeKey("s", modifierFlags: .command)
        try #require(address.waitForNonExistence(timeout: 4))
        app.typeKey("s", modifierFlags: .command)
        try #require(address.waitForExistence(timeout: 4))
        app.typeKey(",", modifierFlags: .command)
        try #require(app.windows["Shortcuts"].waitForExistence(timeout: 5))
        app.menuBars.menuBarItems["Window"].click()
        app.menuItems["Extensions"].firstMatch.click()
        // The sample page has no space of its own, so this pane lists no Safari extension to review.
        #if PLUME_STORE
            let extensions = app.windows["Extensions"]
            let notice = extensions.staticTexts["Extensions need an ordinary space with local storage."].firstMatch
            try #require(notice.waitForExistence(timeout: 5))
            #expect(!extensions.buttons["openChromeStore"].firstMatch.exists)
        #else
            try #require(app.windows["Extensions"].buttons["openChromeStore"].firstMatch.waitForExistence(timeout: 5))
        #endif
        #expect(!app.windows["Shortcuts"].exists)
        #expect(app.windows.count == 2)
        app.typeKey("w", modifierFlags: .command)
        app.webViews.firstMatch.click()
        app.typeKey("t", modifierFlags: .command)
        try #require(app.buttons["tab-2"].waitForExistence(timeout: 4))
        app.typeKey("k", modifierFlags: [.option, .command])
        try #require(app.buttons["tab-2"].waitForNonExistence(timeout: 4))
        app.typeKey("t", modifierFlags: [.shift, .command])
        try #require(app.buttons["tab-2"].waitForExistence(timeout: 4))
        app.webViews.firstMatch.click()
        app.typeKey("w", modifierFlags: .command)
        try #require(app.buttons["tab-2"].waitForNonExistence(timeout: 4))
        #expect(app.buttons["tab-1"].isSelected)
        #expect(app.windows.count == 1)
    }
}
