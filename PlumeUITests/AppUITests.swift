import AppKit
import Testing
import XCUIAutomation

/// What a person sees when Plume opens, and the window commands every Mac app has.
@MainActor
struct AppUITests {
    #if PLUME_STORE
        /// The App Store updates this version, so About only says which one it is.
        @Test(arguments: Appearance.allCases)
        func `About names the version and offers no update`(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance, article: false)
            app.launch()
            defer { app.terminate() }
            let panel = try openAbout(app)
            Attachment.record(panel.screenshot().image, named: "Store About \(appearance)")
            #expect(panel.staticTexts["about-version"].waitForExistence(timeout: 3))
            #expect(!panel.staticTexts["about-status"].exists)
            #expect(!panel.buttons["Check for Updates"].exists)
            try app.performAccessibilityAuditAtAnyScale()
            app.typeKey("w", modifierFlags: .command)
            #expect(app.windows.firstMatch.waitForNonExistence(timeout: 3))
        }

        /// Names of what this version leaves out.
        ///
        /// App Review refuses hidden or missing features that the app talks about.
        private func absent(from words: [String], at place: String) {
            let forbidden = [
                "chrom", "proxy", "kill switch", "interruptor", "mcp", "assistant", "asistente", "update", "actualiza",
            ]
            for word in Set(words) where forbidden.contains(where: word.lowercased().contains) {
                Issue.record("\(place) says “\(word)”")
            }
        }

        @Test(arguments: ["en", "es"])
        func `No menu or setting names what this version leaves out`(language: String) throws {
            let app = XCUIApplication.freshPlume()
            app.launchArguments += ["-AppleLanguages", "(\(language))"]
            app.launch()
            defer { app.terminate() }
            try #require(app.webViews.firstMatch.waitForExistence(timeout: 10))
            // The first one is Apple’s. The Debug menu isn’t in the app that people get.
            for menu in app.menuBars.menuBarItems.allElementsBoundByIndex.dropFirst() where menu.title != "Debug" {
                menu.click()
                // Lines between groups have no title. macOS shows one where two meet.
                let items = menu.menus.firstMatch.children(matching: .menuItem).allElementsBoundByIndex
                    .map(\.title).filter { !$0.isEmpty }
                Attachment.record(menu.menus.firstMatch.screenshot().image, named: "Store menu \(menu.title)")
                app.typeKey(.escape, modifierFlags: [])
                #expect(!items.isEmpty, "\(menu.title) is empty")
                absent(from: items, at: menu.title)
            }
            app.typeKey(",", modifierFlags: .command)
            let settings = app.windows["com_apple_SwiftUI_Settings_window"]
            try #require(settings.waitForExistence(timeout: 5))
            let panes = settings.toolbars.firstMatch.buttons.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
            #expect(panes.count >= 6)
            for pane in panes {
                settings.toolbars.firstMatch.buttons[pane].click()
                try #require(app.windows[pane].waitForExistence(timeout: 4))
                let texts = settings.staticTexts.allElementsBoundByIndex.map { $0.value as? String ?? $0.label }
                let controls = settings.buttons.allElementsBoundByIndex.map(\.label)
                let switches = settings.checkBoxes.allElementsBoundByIndex.map(\.label)
                absent(from: texts + controls + switches, at: pane)
                Attachment.record(settings.screenshot().image, named: "Store \(pane), \(language)")
            }
        }
    #else
        @Test(arguments: Appearance.allCases)
        func about(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance, article: false)
            app.launchArguments += ["-uitest-updates", "YES"]
            app.launch()
            defer { app.terminate() }
            let panel = try openAbout(app)
            Attachment.record(panel.screenshot().image, named: "About \(appearance)")
            try #require(panel.staticTexts["about-version"].waitForExistence(timeout: 2))
            #expect(panel.staticTexts["about-status"].exists)
            try #require(panel.buttons["Try Again"].waitForExistence(timeout: 3))
            panel.buttons["Try Again"].click()
            try #require(panel.buttons["Check for Updates"].waitForExistence(timeout: 3))
            Attachment.record(panel.screenshot().image, named: "Current \(appearance)")
            try app.performAccessibilityAuditAtAnyScale()
            app.typeKey("w", modifierFlags: .command)
            #expect(panel.staticTexts["about-version"].waitForNonExistence(timeout: 3))
            #expect(app.windows.count == 0)
        }

        @Test func aboutDownload() throws {
            let app = XCUIApplication.freshPlume(in: .dark, article: false)
            app.launchArguments += [
                "-uitest-update-progress", "YES", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES",
            ]
            app.launch()
            defer { app.terminate() }
            let panel = try openAbout(app)
            try #require(panel.progressIndicators.firstMatch.waitForExistence(timeout: 4))
            #expect(panel.staticTexts["Versión 0.0.1.1000 · Compilación 1234"].exists)
            Attachment.record(panel.screenshot().image, named: "Downloading")
            try app.performAccessibilityAuditAtAnyScale()
        }

        @Test func aboutReady() throws {
            let app = XCUIApplication.freshPlume(in: .light, article: false)
            app.launchArguments += ["-uitest-update-ready", "YES"]
            app.launch()
            defer { if app.state != .notRunning { app.terminate() } }
            let panel = try openAbout(app)
            let quit = panel.buttons["Update and Restart…"]
            try #require(quit.waitForExistence(timeout: 4))
            #expect(panel.staticTexts["Version 0.0.1.1000 · Build 1234"].exists)
            #expect(
                panel.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Build 1234 didn’t install'")).count
                    == 1)
            Attachment.record(panel.screenshot().image, named: "Ready")
            try app.performAccessibilityAuditAtAnyScale()
            quit.click()
            let cancel = app.buttons["Cancel"].firstMatch
            try #require(cancel.waitForExistence(timeout: 4))
            cancel.click()
            try #require(cancel.waitForNonExistence(timeout: 4))
            #expect(quit.isHittable)
            quit.click()
            let restart = app.buttons["Update and Restart"].firstMatch
            try #require(restart.waitForExistence(timeout: 4))
            restart.click()
            #expect(app.wait(for: .notRunning, timeout: 8))
        }

        /// The sidebar’s sign leads to About, which also says what this Mac lacks.
        @Test(arguments: Appearance.allCases)
        func updateNotices(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance, article: false)
            app.launchArguments += ["-uitest-update-ready", "YES", "-uitest-update-notices", "YES"]
            app.launch()
            defer { if app.state != .notRunning { app.terminate() } }
            let panel = try openAbout(app)
            #expect(panel.descendants(matching: .any)["about-system"].waitForExistence(timeout: 4))
            #expect(panel.descendants(matching: .any)["about-outdated"].exists)
            #expect(panel.buttons["Open Software Update…"].exists)
            Attachment.record(panel.screenshot().image, named: "Notices")
            try app.performAccessibilityAuditAtAnyScale()
            app.typeKey("w", modifierFlags: .command)
            app.typeKey("n", modifierFlags: .command)
            let sign = app.buttons["updateSign"]
            try #require(sign.waitForExistence(timeout: 8))
            #expect(sign.label == "Update ready")
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Sidebar")
            sign.click()
            #expect(app.buttons["Update and Restart…"].waitForExistence(timeout: 4))
        }
    #endif

    private func openAbout(_ app: XCUIApplication) throws -> XCUIElement {
        try #require(app.windows.firstMatch.waitForExistence(timeout: 8))
        // Audit only About. The browser underneath would be obscured by the window under test.
        app.typeKey("w", modifierFlags: [.shift, .command])
        try #require(app.windows.firstMatch.waitForNonExistence(timeout: 5))
        let menu = app.menuBars.menuBarItems.element(boundBy: 1)
        menu.click()
        let item = menu.menuItems.matching(NSPredicate(format: "title == 'About Plume' OR title == 'Acerca de Plume'"))
            .firstMatch
        try #require(item.waitForExistence(timeout: 3))
        item.click()
        try #require(app.windows.firstMatch.waitForExistence(timeout: 5))
        return app.windows.firstMatch
    }

    @Test(arguments: Appearance.allCases)
    func localHTML(_ appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-local-html", "YES"]
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let button = window.webViews.firstMatch.buttons["Run example"]
        try #require(button.waitForExistence(timeout: 10))
        let file = window.buttons["tab-2"]
        try #require(file.waitForExistence(timeout: 4))
        #expect(window.sheets.count == 0 && app.windows.count == 1)
        #expect(window.webViews.firstMatch.frame.height > window.frame.height * 0.9)
        let folder = window.buttons["Choose asset folder…"]
        let toggle = window.buttons["Hide Sidebar"]
        try #require(folder.isHittable && toggle.isHittable)
        let label = window.descendants(matching: .any)["localFileLabel"].firstMatch
        #expect(label.frame.minY > toggle.frame.maxY)
        #expect(folder.frame.minY > toggle.frame.maxY)
        #expect(window.buttons["Reload"].firstMatch.isHittable)
        button.click()
        #expect(!window.webViews.firstMatch.buttons["Ready"].exists)
        window.buttons["File permissions"].click()
        let scripts = app.checkBoxes["Allow JavaScript"]
        try #require(scripts.waitForExistence(timeout: 4))
        #expect(scripts.value as? Int == 0)
        #expect(app.checkBoxes["Allow internet access"].value as? Int == 0)
        scripts.click()
        let once = app.buttons["Allow Once"]
        try #require(once.waitUntilReady())
        once.click()
        try #require(scripts.waitForNonExistence(timeout: 5))
        try #require(button.waitForExistence(timeout: 5))
        button.click()
        let ready = window.webViews.firstMatch.buttons["Ready"]
        try #require(ready.waitForExistence(timeout: 5))
        let width = window.webViews.firstMatch.frame.width
        app.typeKey("s", modifierFlags: .command)
        try #require(toggle.waitForNonExistence(timeout: 4))
        #expect(window.webViews.firstMatch.frame.width > width)
        app.typeKey("s", modifierFlags: .command)
        try #require(toggle.waitForExistence(timeout: 4))
        window.buttons["tab-1"].click()
        try #require(ready.waitForNonExistence(timeout: 4))
        file.click()
        try #require(ready.waitForExistence(timeout: 4))
        Attachment.record(window.screenshot().image, named: "Local HTML \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey("r", modifierFlags: .command)
        try #require(button.waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        #expect(file.waitForNonExistence(timeout: 5))
        #expect(window.buttons["tab-1"].exists && !window.webViews.firstMatch.exists)
    }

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
        try app.performAccessibilityAuditAtAnyScale()
    }

    @Test(arguments: Appearance.allCases)
    func `The document resizes to the window edge and back from full screen`(appearance: Appearance) async throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-resize")
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let page = app.webViews.firstMatch
        let heading = page.staticTexts["Winter in the tide pools"]
        try #require(heading.waitForExistence(timeout: 10))
        // The web view reports the whole HTML document. Its parent scroll view is the visible page.
        let viewport = window.scrollViews.containing(.webView, identifier: nil).firstMatch
        try #require(viewport.exists)
        func resize(by offset: CGVector) {
            let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
                .withOffset(CGVector(dx: -2, dy: -2))
            corner.click(forDuration: 0.2, thenDragTo: corner.withOffset(offset))
        }
        let initial = window.frame
        if initial.width < 1100 || initial.height < 700 {
            resize(by: CGVector(dx: max(0, 1320 - initial.width), dy: max(0, 816 - initial.height)))
        }
        let original = window.frame
        let first = window.screenshot()
        Attachment.record(first.image, named: "Shore, \(appearance)")
        #expect(appearance.matches(first))
        #expect(abs(page.frame.minY - original.minY) < 2)
        #expect(abs(page.frame.maxX - original.maxX) < 2)
        #expect(abs(viewport.frame.maxY - original.maxY) < 2)
        #expect(abs(viewport.frame.minY - original.minY) < 2)
        #expect(abs(viewport.frame.maxX - original.maxX) < 2)
        #expect(page.frame.maxY > viewport.frame.maxY)
        let start = ContinuousClock.now
        resize(by: CGVector(dx: -180, dy: -120))
        let smaller = window.frame
        try #require(smaller.width < original.width && smaller.height < original.height)
        #expect(abs(page.frame.width - (smaller.width - 248)) < 2)
        #expect(abs(viewport.frame.maxY - smaller.maxY) < 2)
        #expect(abs(viewport.frame.width - (smaller.width - 248)) < 2)
        let elapsed = start.duration(to: .now)
        Attachment.record(String(describing: elapsed), named: "Resize including automation")
        app.menuBars.menuBarItems["View"].click()
        app.menuItems["Enter Full Screen"].click()
        let enter = ContinuousClock.now + .seconds(8)
        while window.frame.height <= smaller.height && .now < enter { try await Task.sleep(for: .milliseconds(50)) }
        try #require(window.frame.height > smaller.height)
        try #require(heading.exists)
        let full = window.screenshot()
        Attachment.record(full.image, named: "Full screen, \(appearance)")
        app.typeKey(.escape, modifierFlags: [])
        let exit = ContinuousClock.now + .seconds(8)
        while window.frame.size != smaller.size && .now < exit { try await Task.sleep(for: .milliseconds(50)) }
        #expect(window.frame.size == smaller.size)
        #expect(heading.exists)
        try app.performAccessibilityAuditAtAnyScale()
        // macOS can remember the last size even for a fresh Debug launch.
        resize(by: CGVector(dx: initial.width - smaller.width, dy: initial.height - smaller.height))
        #expect(abs(viewport.frame.maxY - window.frame.maxY) < 2)
        #expect(heading.exists)
    }

    @Test func `Spanish permission choices stay fixed until an explicit answer`() throws {
        let app = XCUIApplication.freshPlume(in: .light)
        app.launchArguments += ["-AppleLanguages", "(es)", "-AppleLocale", "es_MX", "-uitest-permission"]
        app.launch()
        defer { app.terminate() }
        let grant = app.buttons["Permitir"]
        try #require(grant.waitForExistence(timeout: 8))
        let first = grant.frame
        #expect(!app.staticTexts["Saved page"].exists)
        try #require(app.staticTexts["calls.example"].exists)
        try #require(app.staticTexts["Integrado en birds.example"].exists)
        try app.performAccessibilityAuditAtAnyScale()
        #expect(grant.frame == first)
        let window = app.windows.firstMatch
        Attachment.record(window.screenshot().image, named: "Spanish device question")
        app.typeKey(.escape, modifierFlags: [])
        try #require(grant.waitForNonExistence(timeout: 5))
        #expect(app.staticTexts["Saved page"].waitForExistence(timeout: 5))
        let reset = app.buttons["Restablecer permisos del sitio"]
        #expect(!reset.exists)
        app.typeKey("j", modifierFlags: [.command, .option])
        try #require(reset.waitForExistence(timeout: 5))
        #expect(app.staticTexts.matching(identifier: "Sin acceso").count == 2)
        #expect(!app.staticTexts["Cámara activa"].exists)
        #expect(!app.staticTexts["Micrófono activo"].exists)
    }
    /// The audit's measurement must not depend on the Mac that runs it, and must still catch faint text.
    @Test(arguments: [1, 2, 3])
    func `Text contrast is judged the same at every display scale`(scale: Int) throws {
        for (letters, back, readable) in [
            (0.0, 1.0, true), (0.35, 1.0, true), (0.6, 1.0, false),
            (1.0, 0.1, true), (0.7, 0.1, true), (0.35, 0.1, false),
        ] {
            let picture = try #require(label(letters: letters, back: back, outside: back, scale: scale))
            let contrast = try #require(Pixels(picture)?.textContrast)
            #expect((contrast >= XCUIScreenshot.readableContrast) == readable, "\(letters) on \(back): \(contrast)")
        }
        // Small words that fill their own box, as under a page's title. Without high DPI, the soft edges of their
        // letters cover more than what lies behind them, which once made 5 to 1 look like 4.4 to 1.
        for (letters, readable) in [(0.68, true), (0.6, false)] {
            let picture = try #require(label(letters: letters, back: 0.24, outside: 0.24, scale: scale, isTight: true))
            let contrast = try #require(Pixels(picture)?.textContrast)
            #expect((contrast >= XCUIScreenshot.readableContrast) == readable, "Tight \(letters): \(contrast)")
        }
        // Words at the lower edge count, not only the pale symbol above them.
        for (letters, readable) in [(0.1, true), (0.75, false)] {
            let picture = try #require(caption(letters: letters, scale: scale))
            let contrast = try #require(Pixels(picture)?.textContrast)
            #expect((contrast >= XCUIScreenshot.readableContrast) == readable, "Caption \(letters): \(contrast)")
        }
        // What shows at a round button's corners doesn't make its faint label readable.
        let button = try #require(label(letters: 1, back: 0.8, outside: 0, scale: scale))
        #expect(try #require(Pixels(button)?.textContrast) < XCUIScreenshot.readableContrast)
    }

    /// Draws a small label in a capsule, as a display with this scale would show it.
    private func label(letters: Double, back: Double, outside: Double, scale: Int, isTight: Bool = false) -> CGImage? {
        let size = isTight ? CGSize(width: 64, height: 16) : CGSize(width: 150, height: 20)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = unsafe CGContext(
                data: nil, width: Int(size.width) * scale, height: Int(size.height) * scale, bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        let box = CGRect(origin: .zero, size: size)
        context.setFillColor(CGColor(srgbRed: outside, green: outside, blue: outside, alpha: 1))
        context.fill(box)
        context.setFillColor(CGColor(srgbRed: back, green: back, blue: back, alpha: 1))
        context.addPath(unsafe CGPath(roundedRect: box, cornerWidth: 8, cornerHeight: 8, transform: nil))
        context.fillPath()
        let ink = NSColor(srgbRed: letters, green: letters, blue: letters, alpha: 1)
        let font = isTight ? NSFont.systemFont(ofSize: 12, weight: .medium) : NSFont.systemFont(ofSize: 11)
        let text = NSAttributedString(
            string: isTight ? "Not secure" : "Available in Release",
            attributes: [.font: font, .foregroundColor: ink])
        context.textPosition = isTight ? CGPoint(x: 0, y: 4) : CGPoint(x: 14, y: 6)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        return context.makeImage()
    }

    /// Draws a pale symbol with words below it that reach the edge of their box.
    private func caption(letters: Double, scale: Int) -> CGImage? {
        let size = CGSize(width: 206, height: 85)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = unsafe CGContext(
                data: nil, width: Int(size.width) * scale, height: Int(size.height) * scale, bitsPerComponent: 8,
                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(srgbRed: 0.78, green: 0.78, blue: 0.78, alpha: 1))
        context.fill(CGRect(x: 88, y: 48, width: 30, height: 32))
        let ink = NSColor(srgbRed: letters, green: letters, blue: letters, alpha: 1)
        let text = NSAttributedString(
            string: "Nothing was sent to the app",
            attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: ink])
        context.textPosition = CGPoint(x: 1, y: 4)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        return context.makeImage()
    }
}
