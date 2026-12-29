import AppKit
import Testing
import XCUIAutomation

/// Verifies the current space’s download summary without contacting a server.
@MainActor struct DownloadsUITests {
    /// Moving outside the temporary sidebar to pause a transfer keeps the popover usable.
    @Test(arguments: Appearance.allCases)
    func floatingDownloads(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-hidden", "YES", "-uitest-transfers", "YES"]
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 10))
        let window = app.windows.firstMatch
        let center = window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6))
        center.hover()
        let address = app.textFields["address"]
        try #require(address.waitForNonExistence(timeout: 4))
        window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: 9, dy: 0)).hover()
        let downloads = app.buttons["Downloads"].firstMatch
        try #require(downloads.wait(for: \.isHittable, toEqual: true, timeout: 4))
        downloads.click()
        let pause = app.buttons["Pause"].firstMatch
        try #require(pause.waitForExistence(timeout: 4))
        pause.hover()
        try #require(address.exists && pause.isHittable)
        Attachment.record(app.screenshot().image, named: "Floating downloads, \(appearance)")
        pause.click()
        try #require(pause.waitForNonExistence(timeout: 4))
        #expect(app.buttons.matching(identifier: "Resume").count == 2)
        app.typeKey(.escape, modifierFlags: [])
        center.hover()
        #expect(address.waitForNonExistence(timeout: 4))
    }

    #if !PLUME_STORE
        /// A focused Chromium document must not consume Escape intended for Downloads.
        @Test func chromiumDismissal() async throws {
            let app = XCUIApplication.freshPlume(in: .light)
            app.launchArguments += ["-uitest-chromium", "http://127.0.0.1:18081/fixture", "-uitest-transfers", "YES"]
            app.launch()
            defer { app.terminate() }
            let page = app.descendants(matching: .any)["chromiumDocument"].firstMatch
            try #require(page.waitForExistence(timeout: 15))
            for _ in 0..<100 where page.value as? String != "Tidal pools" {
                try await Task.sleep(for: .milliseconds(100))
            }
            try #require(page.value as? String == "Tidal pools")
            page.click()
            app.buttons["Downloads"].firstMatch.click()
            let summary = app.buttons["Show all downloads"].firstMatch
            try #require(summary.waitForExistence(timeout: 4))
            app.typeKey(.escape, modifierFlags: [])
            #expect(summary.waitForNonExistence(timeout: 4))
            #expect(page.value as? String == "Tidal pools")
        }
    #endif

    @Test(arguments: Appearance.allCases)
    func `Pause and resume a transfer and refuse an absent saved file`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-transfers", "YES"]
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 10))
        let downloads = app.buttons["Downloads"]
        try #require(downloads.waitForExistence(timeout: 8))
        downloads.click()
        let showAll = app.buttons["Show all downloads"].firstMatch
        try #require(showAll.waitForExistence(timeout: 4))
        let pause = app.buttons["Pause"].firstMatch
        try #require(pause.exists)
        #expect(showAll.frame.maxY <= pause.frame.minY)
        #expect(app.buttons["Resume"].firstMatch.exists)
        #expect(app.progressIndicators.firstMatch.exists)
        #expect(app.staticTexts["downloadSpeed"].firstMatch.waitForExistence(timeout: 4))
        #expect(app.buttons.matching(identifier: "Cancel download").count == 2)
        let finder = app.buttons["Show in Finder"].firstMatch
        try #require(finder.exists)
        #expect(app.buttons["Remove from List"].firstMatch.exists)
        #expect(!app.staticTexts["Program, script or unknown format"].exists)
        Attachment.record(app.popovers.firstMatch.screenshot().image, named: "Downloads popover, \(appearance)")
        let popover = app.popovers.firstMatch
        let header = showAll.frame
        #expect(pause.isHittable)
        #expect(app.buttons["Resume"].firstMatch.isHittable)
        #expect(!finder.isHittable)
        popover.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -280)
        try #require(finder.wait(for: \.isHittable, toEqual: true, timeout: 4))
        #expect(showAll.frame == header)
        Attachment.record(popover.screenshot().image, named: "Earlier downloads, \(appearance)")
        app.typeKey(.escape, modifierFlags: [])
        try #require(showAll.waitForNonExistence(timeout: 4))
        downloads.click()
        try #require(showAll.waitForExistence(timeout: 4))
        showAll.click()
        let window = app.windows["Downloads"].firstMatch
        try #require(window.waitForExistence(timeout: 4))
        let rows = window.descendants(matching: .any).matching(identifier: "downloadRow")
        let shore = rows.containing(.staticText, identifier: "shore.example").firstMatch
        try #require(shore.buttons["Pause"].waitForExistence(timeout: 4))
        shore.buttons["Pause"].click()
        try #require(shore.staticTexts["Paused"].waitForExistence(timeout: 4))
        #expect(!shore.staticTexts["downloadSpeed"].exists)
        shore.buttons["Resume"].click()
        try #require(shore.buttons["Pause"].waitForExistence(timeout: 4))
        try #require(shore.staticTexts["downloadSpeed"].waitForExistence(timeout: 4))
        shore.buttons["Cancel download"].click()
        let cancelled = rows.containing(.staticText, identifier: "Cancelled").firstMatch
        try #require(cancelled.waitForExistence(timeout: 4))
        #expect(cancelled.staticTexts["shore.example"].exists)
        #expect(!cancelled.buttons["Cancel download"].exists)
        let again = cancelled.buttons["Download Again"]
        try #require(again.waitForExistence(timeout: 4))
        again.click()
        try #require(
            rows.containing(.staticText, identifier: "shore.example")
                .containing(.button, identifier: "Pause").firstMatch.waitForExistence(timeout: 4))
        #expect(cancelled.exists)
        cancelled.buttons["Remove from List"].click()
        try #require(cancelled.waitForNonExistence(timeout: 4))
        #expect(rows.containing(.staticText, identifier: "shore.example").count == 1)
        let saved = rows.containing(.staticText, identifier: "FieldNotes.download").firstMatch
        try #require(saved.buttons["Show in Finder"].waitForExistence(timeout: 4))
        saved.buttons["Show in Finder"].click()
        #expect(saved.staticTexts["File missing or no longer verified."].waitForExistence(timeout: 4))
        app.separateWindowsForAudit()
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Downloads window, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        saved.buttons["Remove from List"].click()
        try #require(saved.waitForNonExistence(timeout: 4))
        app.typeKey("q", modifierFlags: .command)
        let quit = app.buttons["Stop and Quit"].firstMatch
        try #require(quit.waitForExistence(timeout: 5))
        quit.click()
        #expect(app.wait(for: .notRunning, timeout: 8))
    }

    /// An offline site whose buttons start downloads: two that the app plays, and two real files the page makes itself.
    private static let page = """
        <!doctype html><html lang=en><title>Birds</title><style>:root{color-scheme:light dark}
        body{font:20px system-ui;margin:80px 60px}button{display:block;font-size:20px;margin:24px 0}</style>
        <main><h1>Birds of the coast</h1>
        <button onclick="document.title='play one'">Long download</button>
        <button onclick="document.title='play fail'">Broken download</button>
        <button onclick="later('Bird count.csv')">Bird count</button>
        <button onclick="later('Bird tool.dmg')">Bird tool</button></main>
        <script>function later(name){setTimeout(()=>{const a=document.createElement('a');
        a.href=URL.createObjectURL(new Blob(['bird,count\\n']));a.download=name;a.click()},1500)}</script></html>
        """

    private func launchPage(_ appearance: Appearance, options: [String] = []) throws -> XCUIApplication {
        let app = XCUIApplication.freshPlume(in: appearance)
        // Xcode reads an argument like a shell: it cuts at a line break and drops quotes.
        let page = try #require(Self.page.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        app.launchArguments +=
            ["-preview-arrival", "YES", "-uitest-page", page, "-uitest-page-trusted", "YES"] + options
        app.launch()
        try #require(app.webViews.firstMatch.buttons["Long download"].waitForExistence(timeout: 10))
        return app
    }

    /// The longest words in the smallest window, where the notice has the least room.
    @Test func smallArrival() throws {
        let app = try launchPage(.light, options: ["-AppleLanguages", "(es)"])
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(
            CGVector(dx: -2, dy: -2))
        corner.click(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: -1200, dy: -800)))
        #expect(window.frame.width < 800 && window.frame.height < 540)
        app.webViews.firstMatch.buttons["Broken download"].click()
        let notice = app.descendants(matching: .any)["downloadNotice"].firstMatch
        let stopped = notice.staticTexts["La descarga se detuvo. No se guardó."].firstMatch
        try #require(stopped.waitForExistence(timeout: 8))
        Attachment.record(window.screenshot().image, named: "Download failed, small window in Spanish")
        #expect(window.frame.contains(notice.frame) && notice.frame.contains(stopped.frame))
    }

    @Test(arguments: Appearance.allCases)
    func arrival(appearance: Appearance) throws {
        let app = try launchPage(appearance)
        defer { app.terminate() }
        #expect(!app.buttons["Downloads"].exists)
        app.webViews.firstMatch.buttons["Long download"].click()
        let notice = app.descendants(matching: .any)["downloadNotice"].firstMatch
        try #require(notice.waitForExistence(timeout: 4))
        #expect(notice.staticTexts["Bird count 2026.pdf"].exists && notice.staticTexts["birds.example"].exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Download starts, \(appearance)")
        // The address stays usable, and the notice leaves by itself.
        #expect(notice.waitForNonExistence(timeout: 5))
        app.buttons["Downloads"].firstMatch.click()
        let cancel = app.buttons.matching(identifier: "Cancel download").firstMatch
        try #require(cancel.waitForExistence(timeout: 5))
        #expect(!notice.exists)
        cancel.click()
        #expect(cancel.waitForNonExistence(timeout: 5))
        let rows = app.descendants(matching: .any).matching(identifier: "downloadRow")
        let cancelled = rows.containing(.staticText, identifier: "Cancelled").firstMatch
        try #require(cancelled.waitForExistence(timeout: 4))
        #expect(app.buttons["Downloads"].firstMatch.exists)
        let popover = app.popovers.firstMatch
        let singleHeight = popover.frame.height
        #expect(singleHeight < cancelled.frame.height + 110)
        Attachment.record(popover.screenshot().image, named: "Single cancelled download")
        let again = cancelled.buttons["Download Again"]
        try #require(again.waitForExistence(timeout: 4))
        again.click()
        try #require(cancel.waitForExistence(timeout: 4))
        #expect(cancelled.exists)
        // The open list already shows the new file.
        #expect(!notice.exists)
        let pairHeight = popover.frame.height
        #expect(pairHeight > singleHeight)
        Attachment.record(popover.screenshot().image, named: "Two downloads")
        cancelled.buttons["Remove from List"].click()
        try #require(cancelled.waitForNonExistence(timeout: 4))
        #expect(popover.frame.height < pairHeight)
        Attachment.record(popover.screenshot().image, named: "Single running download")
        cancel.click()
        try #require(cancelled.waitForExistence(timeout: 4))
        cancelled.buttons["Remove from List"].click()
        #expect(app.buttons["Downloads"].firstMatch.waitForNonExistence(timeout: 5))
    }

    /// With the sidebar hidden, a button stands in for Downloads and leaves with the notice.
    @Test func hiddenArrival() throws {
        let app = try launchPage(.dark, options: ["-uitest-hidden", "YES", "-uitest-still", "YES"])
        defer { app.terminate() }
        app.webViews.firstMatch.buttons["Long download"].click()
        let notice = app.descendants(matching: .any)["downloadNotice"].firstMatch
        let landing = app.buttons["downloadLanding"].firstMatch
        try #require(notice.waitForExistence(timeout: 4))
        #expect(landing.exists && landing.frame.maxX < notice.frame.minX)
        #expect(app.windows.firstMatch.frame.contains(notice.frame))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Download starts, hidden sidebar")
        #expect(notice.waitForNonExistence(timeout: 5))
        #expect(landing.waitForNonExistence(timeout: 2))
    }

    @Test func failedArrival() throws {
        let app = try launchPage(.light)
        defer { app.terminate() }
        app.webViews.firstMatch.buttons["Broken download"].click()
        let notice = app.descendants(matching: .any)["downloadNotice"].firstMatch
        let retry = notice.buttons["Retry"].firstMatch
        try #require(retry.waitForExistence(timeout: 9))
        // The pointer on the notice keeps it open for the audit.
        retry.hover()
        #expect(notice.staticTexts["The download stopped. Not saved."].exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Download failed")
        try app.performAccessibilityAuditAtAnyScale()
        retry.click()
        #expect(retry.waitForNonExistence(timeout: 4))
    }

    /// A trusted site saves its next file at once, an app still asks, and the trust can be taken back.
    @Test(arguments: Appearance.allCases)
    func trustedSite(appearance: Appearance) throws {
        let app = try launchPage(appearance)
        defer { app.terminate() }
        let site = app.webViews.firstMatch.buttons
        let question = app.buttons["Cancel"].firstMatch
        let always = app.buttons["saveAlways"].firstMatch
        site["Bird count"].click()
        try #require(question.waitForExistence(timeout: 6))
        try #require(always.waitUntilReady())
        #expect(app.staticTexts["Download this file?"].exists)
        #expect(app.descendants(matching: .any)["saveOptions"].firstMatch.exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Download question, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        always.click()
        let notice = app.descendants(matching: .any)["downloadNotice"].firstMatch
        try #require(notice.buttons["Show in Finder"].firstMatch.waitForExistence(timeout: 6))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Download saved, \(appearance)")
        try #require(notice.waitForNonExistence(timeout: 7))

        site["Bird count"].click()
        #expect(notice.waitForExistence(timeout: 6))
        #expect(!question.exists)
        try #require(notice.waitForNonExistence(timeout: 7))

        site["Bird tool"].click()
        try #require(question.waitForExistence(timeout: 6))
        #expect(!always.exists)
        #expect(app.buttons["Save"].firstMatch.exists)
        question.click()
        try #require(question.waitForNonExistence(timeout: 4))

        app.buttons["siteInfo"].firstMatch.click()
        let trust = app.descendants(matching: .any)["site-downloads"].firstMatch
        try #require(trust.waitForExistence(timeout: 5))
        for _ in 0..<8 where !trust.isHittable { app.popovers.firstMatch.scroll(byDeltaX: 0, deltaY: -90) }
        #expect(trust.value as? Int == 1)
        Attachment.record(app.popovers.firstMatch.screenshot().image, named: "Trusted site, \(appearance)")
        trust.click()
        #expect(trust.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        #expect(trust.value as? Int == 0)
        app.typeKey(.escape, modifierFlags: [])
        try #require(trust.waitForNonExistence(timeout: 4))
        site["Bird count"].click()
        try #require(question.waitForExistence(timeout: 6))
        question.click()
        #expect(question.waitForNonExistence(timeout: 4))
    }

    @Test(arguments: Appearance.allCases)
    func `An empty download list closes with Escape`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        defer { app.terminate() }
        let article = app.webViews.firstMatch.staticTexts["Flight feathers"]
        try #require(article.waitForExistence(timeout: 10))
        #expect(!app.buttons["Downloads"].exists)
        app.menuBars.menuBarItems["Window"].click()
        app.menuItems["Downloads"].firstMatch.click()
        let empty = app.staticTexts["No downloads yet."]
        try #require(empty.waitForExistence(timeout: 5))
        // The pointer stays where the menu item was, which can rest on a toolbar button and show its help tag.
        empty.hover()
        try #require(app.helpTags.firstMatch.waitForNonExistence(timeout: 3))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Empty downloads, \(appearance)")
        app.separateWindowsForAudit()
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Downloads window, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        #expect(empty.waitForNonExistence(timeout: 5))
        #expect(article.exists)
    }
}
