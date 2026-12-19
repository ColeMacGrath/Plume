import AppKit
import Testing
import XCUIAutomation

/// What a person sees when Plume opens, and the window commands every Mac app has.
@MainActor
struct AppUITests {
    @Test func localHTML() throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launchArguments += ["-uitest-local-html", "YES"]
        app.launch()
        defer { app.terminate() }
        let button = app.webViews.firstMatch.buttons["Run example"]
        try #require(button.waitForExistence(timeout: 10))
        button.click()
        #expect(app.webViews.firstMatch.buttons["Ready"].waitForExistence(timeout: 5))
        #expect(app.buttons["Choose asset folder…"].exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Local HTML")
        app.buttons["Done"].firstMatch.click()
        #expect(app.webViews.firstMatch.waitForNonExistence(timeout: 5))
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
