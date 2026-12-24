import AppKit
import Testing
import XCUIAutomation

/// What a person sees when Plume opens, and the window commands every Mac app has.
@MainActor
struct AppUITests {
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
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("w", modifierFlags: .command)
        #expect(panel.staticTexts["about-version"].waitForNonExistence(timeout: 3))
        #expect(app.windows.count == 0)
    }

    @Test func aboutDownload() throws {
        let app = XCUIApplication.freshPlume(in: .dark, article: false)
        app.launchArguments += ["-uitest-update-progress", "YES", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        defer { app.terminate() }
        let panel = try openAbout(app)
        try #require(panel.progressIndicators.firstMatch.waitForExistence(timeout: 4))
        #expect(panel.staticTexts["Versión 0.1.1000 · Compilación 1234"].exists)
        Attachment.record(panel.screenshot().image, named: "Downloading")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }

    @Test func aboutReady() throws {
        let app = XCUIApplication.freshPlume(in: .light, article: false)
        app.launchArguments += ["-uitest-update-ready", "YES"]
        app.launch()
        defer { if app.state != .notRunning { app.terminate() } }
        let panel = try openAbout(app)
        let quit = panel.buttons["Quit to Update"]
        try #require(quit.waitForExistence(timeout: 4))
        #expect(panel.staticTexts["Version 0.1.1000 · Build 1234"].exists)
        #expect(
            panel.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Build 1234 didn’t install'")).count == 1)
        Attachment.record(panel.screenshot().image, named: "Ready")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        quit.click()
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
        try app.performAccessibilityAudit { app.isSystemContainer($0) || app.isMisreadText($0) }
        app.typeKey("w", modifierFlags: .command)
        app.typeKey("n", modifierFlags: .command)
        let sign = app.buttons["updateSign"]
        try #require(sign.waitForExistence(timeout: 8))
        #expect(sign.label == "Update ready")
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Sidebar")
        sign.click()
        #expect(app.buttons["Quit to Update"].waitForExistence(timeout: 4))
    }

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
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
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
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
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
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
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
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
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
}
