import AppKit
import Testing
import XCUIAutomation

/// Exercises pinning and reopening an offline page from the keyboard.
@MainActor struct TabsUITests {
    @Test(arguments: Appearance.allCases)
    func returningWindow(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-sidebar")
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let article = app.webViews.firstMatch.staticTexts["Winter in the tide pools"]
        try #require(article.waitForExistence(timeout: 10))
        let other = app.windows.element(boundBy: 1)
        app.typeKey("n", modifierFlags: .command)
        try #require(other.waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        try #require(other.waitForNonExistence(timeout: 5))
        try #require(article.waitForExistence(timeout: 5))
        let toggle = window.buttons["Hide Sidebar"]
        try #require(toggle.waitForExistence(timeout: 4))
        Attachment.record(window.screenshot().image, named: "Returned, \(appearance)")
        let close = window.buttons[XCUIIdentifierCloseWindow]
        let minimize = window.buttons[XCUIIdentifierMinimizeWindow]
        let zoom = window.buttons[XCUIIdentifierFullScreenWindow]
        for control in [close, minimize, zoom] {
            try #require(control.exists)
            #expect(control.isHittable)
            #expect(abs(control.frame.midY - toggle.frame.midY) < 2)
        }
        #expect(close.frame.maxX < minimize.frame.minX)
        #expect(minimize.frame.maxX < zoom.frame.minX)
        #expect(zoom.frame.maxX < toggle.frame.minX)
        let origin = window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
        origin.withOffset(CGVector(dx: 23, dy: 27)).click()
        #expect(window.waitForNonExistence(timeout: 5))
    }

    @Test(arguments: Appearance.allCases)
    func slideOver(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-sidebar")
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let article = app.webViews.firstMatch.staticTexts["Winter in the tide pools"]
        try #require(article.waitForExistence(timeout: 10))
        let viewport = window.scrollViews.containing(.webView, identifier: nil).firstMatch
        let fixed = viewport.frame
        let close = window.buttons[XCUIIdentifierCloseWindow]
        let minimize = window.buttons[XCUIIdentifierMinimizeWindow]
        let zoom = window.buttons[XCUIIdentifierFullScreenWindow]
        func checkHeader(_ toggle: String) throws {
            let button = app.buttons[toggle]
            try #require(button.waitForExistence(timeout: 4))
            try #require(close.exists && minimize.exists)
            let center = button.frame.midY
            #expect(abs(close.frame.midY - center) < 2)
            #expect(abs(minimize.frame.midY - center) < 2)
            try #require(zoom.exists)
            #expect(abs(zoom.frame.midY - center) < 2)
        }
        try checkHeader("Hide Sidebar")
        let center = window.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6))
        let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: 9, dy: 0))
        let address = app.textFields["address"]
        center.hover()
        app.typeKey("s", modifierFlags: [.control, .command])
        try #require(address.waitForNonExistence(timeout: 4))
        let wide = viewport.frame
        #expect(abs(wide.width - fixed.width - 248) < 2)
        #expect(abs(wide.width - window.frame.width) < 2)
        Attachment.record(window.screenshot().image, named: "Hidden, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        let start = ContinuousClock.now
        edge.hover()
        try #require(address.waitForExistence(timeout: 4))
        try checkHeader("Show Sidebar")
        #expect(viewport.frame == wide)
        #expect(article.exists)
        Attachment.record(String(describing: start.duration(to: .now)), named: "Hover including automation")
        Attachment.record(window.screenshot().image, named: "Floating, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        center.hover()
        try #require(address.waitForNonExistence(timeout: 4))
        #expect(viewport.frame == wide)
        app.typeKey("s", modifierFlags: [.control, .command])
        try #require(address.waitForExistence(timeout: 4))
        #expect(viewport.frame == fixed)
        try checkHeader("Hide Sidebar")
        Attachment.record(window.screenshot().image, named: "Fixed after shortcut, \(appearance)")
        #expect(article.exists)
        app.buttons["Hide Sidebar"].click()
        try #require(address.waitForNonExistence(timeout: 4))
        // Move straight to the edge without leaving the previous panel footprint.
        edge.hover()
        try #require(address.waitForExistence(timeout: 4))
        #expect(viewport.frame == wide)
        center.hover()
        try #require(address.waitForNonExistence(timeout: 4))
        edge.hover()
        try #require(address.waitForExistence(timeout: 4))
        let origin = window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
        origin.withOffset(CGVector(dx: 33, dy: 37)).click()
        #expect(window.waitForNonExistence(timeout: 5))
    }

    @Test(arguments: Appearance.allCases)
    func questionBesideSidebar(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-sidebar", "-uitest-question"]
        app.launch()
        defer { app.terminate() }
        let stay = app.buttons["Stay"]
        let window = app.windows.firstMatch
        try #require(stay.waitForExistence(timeout: 10))
        let address = app.textFields["address"]
        try #require(address.exists)
        #expect(!app.webViews.firstMatch.staticTexts["Winter in the tide pools"].exists)
        #expect(stay.frame.minX > address.frame.maxX)
        #expect(stay.frame.minX < window.frame.minX + 340)
        #expect(stay.frame.maxX < app.buttons["Leave page"].frame.minX)
        Attachment.record(window.screenshot().image, named: "Question, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey(.escape, modifierFlags: [])
        try #require(stay.waitForNonExistence(timeout: 5))
        #expect(app.webViews.firstMatch.staticTexts["Winter in the tide pools"].waitForExistence(timeout: 4))
    }

    @Test func hiddenRequest() throws {
        let app = XCUIApplication.freshPlume()
        app.launchArguments += ["-uitest-hidden", "-uitest-permission"]
        app.launch()
        defer { app.terminate() }
        let choice = app.buttons["Allow"]
        try #require(choice.waitForExistence(timeout: 8))
        let window = app.windows.firstMatch
        let site = app.staticTexts.matching(NSPredicate(format: "value == %@", "birds.example")).firstMatch
        try #require(site.waitForExistence(timeout: 4))
        #expect(app.staticTexts["calls.example"].exists)
        #expect(app.staticTexts["Embedded in birds.example"].exists)
        #expect(site.frame.maxY < choice.frame.minY)
        let deny = app.buttons["Don’t allow"]
        try #require(deny.exists)
        #expect(deny.frame.maxX < choice.frame.minX)
        #expect(deny.frame.minX < window.frame.minX + 90)
        let frame = choice.frame
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).hover()
        app.typeKey("s", modifierFlags: [.control, .command])
        #expect(!app.textFields["address"].exists)
        #expect(choice.frame == frame)
        #expect(site.exists)
        Attachment.record(window.screenshot().image, named: "Question, hidden")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey(.escape, modifierFlags: [])
        try #require(choice.waitForNonExistence(timeout: 5))
        #expect(!app.staticTexts["Camera on"].exists)
    }

    @Test func hiddenIdentity() throws {
        let app = XCUIApplication.freshPlume()
        app.launchArguments.append("-uitest-navigation")
        app.launch()
        defer { app.terminate() }
        let address = app.textFields["address"]
        try #require(address.waitForExistence(timeout: 8))
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)).hover()
        app.typeKey("s", modifierFlags: [.command, .control])
        try #require(address.waitForNonExistence(timeout: 4))
        for host in ["garden.example", "tidewater.example"] {
            app.typeKey("l", modifierFlags: .command)
            try #require(address.waitForExistence(timeout: 4))
            address.typeText(host)
            address.typeKey(.return, modifierFlags: [])
            try #require(address.waitForNonExistence(timeout: 4))
            let identity = app.staticTexts.matching(NSPredicate(format: "value == %@", host)).firstMatch
            try #require(identity.waitForExistence(timeout: 3))
            #expect(app.staticTexts["Not secure"].exists)
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Committed site")
            try #require(identity.waitForNonExistence(timeout: 6))
        }
    }

    @Test(arguments: Appearance.allCases)
    func `The sidebar moves a tab into pins and keeps the selected document`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-sidebar")
        app.launch()
        defer { app.terminate() }
        let current = app.buttons["tab-7"]
        let heading = app.webViews.firstMatch.staticTexts["Winter in the tide pools"]
        try #require(heading.waitForExistence(timeout: 10))
        try #require(current.exists)
        let window = app.windows.firstMatch
        let initial = window.frame.size
        func resize(to size: CGSize) {
            let actual = window.frame.size
            let delta = CGVector(dx: size.width - actual.width, dy: size.height - actual.height)
            guard abs(delta.dx) > 2 || abs(delta.dy) > 2 else { return }
            let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
                .withOffset(CGVector(dx: -2, dy: -2))
            corner.click(forDuration: 0.2, thenDragTo: corner.withOffset(delta))
        }
        resize(to: CGSize(width: 1320, height: 816))
        defer { resize(to: initial) }
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).click()
        try #require(app.helpTags.firstMatch.waitForNonExistence(timeout: 3))
        let photo = window.screenshot()
        Attachment.record(photo.image, named: "Sidebar, \(appearance)")
        #expect(
            appearance.matches(
                window.scrollViews.containing(.webView, identifier: nil).firstMatch.screenshot(),
                sampleLeadingPadding: true))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        let source = app.buttons["tab-8"]
        try #require(source.label.contains("How sea stars heal"))
        source.click(forDuration: 0.3, thenDragTo: app.buttons["tab-2"])
        let moved = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "How sea stars heal")).firstMatch
        try #require(moved.waitForExistence(timeout: 5))
        #expect(moved.frame.minY < app.buttons["tab-5"].frame.minY)
        #expect(heading.exists)
        moved.click()
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        app.buttons["Unpin tab"].click()
        try #require(app.buttons["Pin tab"].waitForExistence(timeout: 5))
        app.buttons["Pin tab"].click()
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        app.buttons["New tab"].click()
        try #require(app.buttons["Pin tab"].waitForExistence(timeout: 5))
        app.typeKey("k", modifierFlags: [.option, .command])
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        #expect(app.buttons["tab-8"].label.contains("Winter in the tide pools"))
        #expect(!app.buttons["tab-12"].exists)
        app.buttons["Downloads"].click()
        #expect(app.staticTexts["No downloads yet."].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).click()
    }

    @Test func `Keyboard selection and scrolling in three hundred tabs`() throws {
        let app = XCUIApplication.freshPlume()
        app.launchArguments += ["-uitest-sidebar", "-uitest-many-tabs"]
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.staticTexts["Winter in the tide pools"].waitForExistence(timeout: 10))
        app.typeKey("9", modifierFlags: .command)
        app.typeKey(.downArrow, modifierFlags: [])
        try #require(app.staticTexts["stars.example"].waitForExistence(timeout: 5))
        let long = app.buttons["tab-12"]
        try #require(long.waitForExistence(timeout: 5))
        #expect(long.label.contains("A long title"))
        #expect(long.label.count < 200)
        let point = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5))
        let start = ContinuousClock.now
        for _ in 0..<10 { point.scroll(byDeltaX: 0, deltaY: -160) }
        #expect(app.buttons["tab-60"].waitForExistence(timeout: 4))
        Attachment.record(
            String(describing: start.duration(to: .now)), named: "Ten sidebar scrolls including automation")
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Long list")
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        let pinned = app.buttons["tab-7"]
        try #require(pinned.waitForExistence(timeout: 5))
        #expect(pinned.label.contains("How sea stars heal"))
        #expect(app.windows.firstMatch.frame.contains(pinned.frame))
        app.typeKey("p", modifierFlags: [.option, .command])
        let last = app.buttons["tab-300"]
        try #require(last.waitForExistence(timeout: 5))
        #expect(last.label.contains("How sea stars heal"))
        #expect(app.windows.firstMatch.frame.contains(last.frame))
    }

    @Test func `Quit restores the pin without system scene restoration`() throws {
        let app = XCUIApplication.freshPlume()
        app.launchArguments += ["-uitest-session", UUID().uuidString]
        app.launch()
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        try #require(app.wait(for: .notRunning, timeout: 8))
        app.launch()
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 8))
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        app.typeKey("w", modifierFlags: .command)
        try #require(app.windows.firstMatch.waitForNonExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        try #require(app.wait(for: .notRunning, timeout: 8))
    }

    @Test(arguments: Appearance.allCases)
    func `An idle article wakes when selected`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-sleep")
        app.launch()
        let heading = app.webViews.firstMatch.staticTexts["Flight feathers"]
        try #require(heading.waitForExistence(timeout: 8))
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        app.typeKey("t", modifierFlags: .command)
        try #require(app.buttons["Pin tab"].waitForExistence(timeout: 5))
        try #require(heading.waitForExistence(timeout: 8))
        app.typeKey("9", modifierFlags: .command)
        let sleeping = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Asleep")).firstMatch
        try #require(sleeping.waitForExistence(timeout: 8))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Asleep, \(appearance)")
        sleeping.click()
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Waking, \(appearance)")
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        try #require(heading.waitForExistence(timeout: 8))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Awake, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }

    @Test(arguments: Appearance.allCases)
    func `A closed pin reopens in its window`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        let page = app.webViews.firstMatch
        try #require(page.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        app.buttons["Close tab"].click()
        try #require(page.waitForNonExistence(timeout: 5))
        try #require(app.buttons["Reopen pinned tab"].waitForExistence(timeout: 5))
        let picture = app.windows.firstMatch.screenshot()
        Attachment.record(picture.image, named: "Closed pin, \(appearance)")
        #expect(appearance.matches(picture))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("t", modifierFlags: [.shift, .command])
        try #require(page.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        #expect(app.buttons["Unpin tab"].exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Open pin, \(appearance)")
        app.typeKey("t", modifierFlags: .command)
        try #require(app.buttons["Pin tab"].waitForExistence(timeout: 5))
        app.typeKey("9", modifierFlags: .command)
        let first = app.buttons["tab-1"]
        try #require(first.waitForExistence(timeout: 5))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        first.click()
        try #require(app.buttons["Unpin tab"].waitForExistence(timeout: 5))
        #expect(app.windows.count == 1)
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }
}
