import AppKit
import Testing
import XCUIAutomation
import XCTest

/// Opens only offline sites from a native start page.
@MainActor struct StartPageUITests {
    @Test(arguments: Appearance.allCases)
    func clickToSearch(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-preview-command-library", "YES"]
        app.launch()
        defer { app.terminate() }
        let start = app.textFields["startSearch"]
        let command = app.textFields["commandSearch"]
        try #require(start.waitForExistence(timeout: 8))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Before search, \(appearance)")
        start.click()
        try #require(command.waitForExistence(timeout: 4))
        app.typeText("example")
        let rows = app.buttons.matching(identifier: "commandMatch")
        try #require(rows.element(boundBy: 2).waitForExistence(timeout: 4))
        #expect(rows.element(boundBy: 1).label.contains("chart.example"))
        #expect(rows.element(boundBy: 2).label.contains("cove.example"))
        #expect(command.value as? String == "example")
        #expect(!start.exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Start search, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        try #require(start.waitForExistence(timeout: 4))
        app.typeText("cove")
        start.click()
        try #require(command.waitForExistence(timeout: 4))
        #expect(command.value as? String == "cove")
        try #require(rows.element(boundBy: 1).waitForExistence(timeout: 4))
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        #expect(app.staticTexts["cove.example"].firstMatch.waitForExistence(timeout: 5))
    }

    /// Both lines of the clock must remain on screen after returning to the shelf.
    private func checkClock(_ app: XCUIApplication) throws {
        let time = app.staticTexts["startTime"], date = app.staticTexts["startDate"]
        try #require(time.waitForExistence(timeout: 5) && date.waitForExistence(timeout: 5))
        let frame = app.windows.firstMatch.frame
        #expect(frame.contains(time.frame) && frame.contains(date.frame))
        #expect(time.frame.maxY <= date.frame.minY && date.frame.maxY <= app.textFields["startSearch"].frame.minY)
    }

    @Test(arguments: Appearance.allCases)
    func startTyping(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launch()
        defer { app.terminate() }
        let field = app.textFields["startSearch"]
        let command = app.textFields["commandSearch"]
        try #require(field.waitForExistence(timeout: 8))
        app.typeText("garden.example")
        try #require(field.value as? String == "garden.example")
        app.typeKey(.return, modifierFlags: [])
        try #require(app.staticTexts["Saved page"].waitForExistence(timeout: 5))

        app.typeKey("w", modifierFlags: .command)
        try #require(field.waitForExistence(timeout: 5))
        app.typeText("shore")
        try #require(field.value as? String == "shore")
        app.typeKey("t", modifierFlags: .command)
        try #require(command.waitForExistence(timeout: 4))
        app.typeKey(.escape, modifierFlags: [])
        try #require(field.waitForExistence(timeout: 4))
        try #require(field.value as? String == "shore")
        app.typeKey(.escape, modifierFlags: [])
        app.typeText("coast")
        try #require(field.value as? String == "coast")

        app.typeKey("t", modifierFlags: .command)
        try #require(command.waitForExistence(timeout: 4))
        app.typeKey(.return, modifierFlags: [])
        try #require(field.waitForExistence(timeout: 4))
        app.typeText("tide")
        try #require(field.value as? String == "tide")
        try checkClock(app)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Start typing")
        try app.performAccessibilityAuditAtAnyScale()
    }

    @Test(arguments: Appearance.allCases)
    func `Open a pin by click and by arrow keys with the sidebar hidden`(appearance: Appearance) async throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments.append("-uitest-start")
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let search = app.textFields["startSearch"]
        let maps = app.buttons["shelf-4"]
        try #require(maps.waitForExistence(timeout: 8))
        #expect(!app.webViews.firstMatch.exists)
        #expect(maps.label == "Maps")
        #expect(maps.value as? String == "Closed")
        #expect(app.buttons["shelf-1"].value as? String == "Open")
        try app.performAccessibilityAuditAtAnyScale()
        let pins = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'shelf-'"))
        let last = try #require(pins.allElementsBoundByIndex.compactMap { Int($0.identifier.dropFirst(6)) }.max())
        for index in [1, last] {
            app.buttons["shelf-\(index)"].hover()
            try await Task.sleep(for: .milliseconds(250))
            Attachment.record(window.screenshot().image, named: "Edge \(index), \(appearance)")
        }
        maps.hover()
        // Capture the settled glass and label after the entry animation.
        try await Task.sleep(for: .milliseconds(250))
        Attachment.record(window.screenshot().image, named: "Start, \(appearance)")
        // The placeholder fills the leading edge. The empty midpoint shows the actual field fill.
        #expect(appearance.matches(search.screenshot()))
        maps.click()
        let site = app.staticTexts.matching(NSPredicate(format: "value == %@", "maps.example")).firstMatch
        try #require(site.waitForExistence(timeout: 5))
        app.typeKey("t", modifierFlags: .command)
        try #require(app.textFields["commandSearch"].waitForExistence(timeout: 5))
        app.typeKey(.return, modifierFlags: [])
        try #require(search.waitForExistence(timeout: 5))
        #expect(maps.value as? String == "Open")
        app.typeKey("s", modifierFlags: .command)
        try #require(app.buttons["New tab"].waitForNonExistence(timeout: 5))
        app.typeKey("l", modifierFlags: .command)
        search.hover()
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.rightArrow, modifierFlags: [])
        try await Task.sleep(for: .milliseconds(200))
        Attachment.record(window.screenshot().image, named: "Start hidden, \(appearance)")
        app.typeKey(.return, modifierFlags: [])
        // Selection must finish while the sidebar is hidden. Reveal it only to read the persistent address.
        try #require(app.staticTexts["Saved page"].waitForExistence(timeout: 5))
        try #require(app.buttons["New tab"].waitForNonExistence(timeout: 3))
        app.typeKey("s", modifierFlags: .command)
        let next = app.staticTexts.matching(NSPredicate(format: "value == %@", "calendar.example")).firstMatch
        try #require(next.waitForExistence(timeout: 3))
    }

    @Test(arguments: Appearance.allCases)
    func freshPins(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-start", "YES", "-uitest-closed-pins", "YES"]
        app.launch()
        defer { app.terminate() }
        let maps = app.buttons["shelf-4"]
        try #require(maps.waitForExistence(timeout: 8))
        #expect(maps.value as? String == "Closed")
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Closed pins \(appearance)")
        maps.click()
        try #require(app.staticTexts["Saved page"].waitForExistence(timeout: 5))
        let back = app.buttons["Back"].firstMatch
        try #require(back.isEnabled)
        back.click()
        try #require(app.textFields["startSearch"].waitForExistence(timeout: 5))
        #expect(maps.value as? String == "Open")
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Returned shelf \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
    }

    @Test(arguments: [false, true])
    func `Return from a pin with and without movement`(still: Bool) throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launchArguments.append("-uitest-start")
        if still { app.launchArguments.append("-uitest-still") }
        app.launch()
        defer { app.terminate() }
        let maps = app.buttons["shelf-4"]
        try #require(maps.waitForExistence(timeout: 8))
        maps.click()
        let back = app.buttons["Back"].firstMatch
        try #require(back.waitForExistence(timeout: 5))
        try #require(app.buttons["reverseShelf"].waitForNonExistence(timeout: 4))
        try #require(back.isEnabled)
        back.click()
        try #require(app.textFields["startSearch"].waitForExistence(timeout: 5))
        #expect(maps.value as? String == "Open")
        app.typeText("shore")
        try #require(app.textFields["startSearch"].value as? String == "shore")
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        app.typeText("tide")
        try #require(app.textFields["startSearch"].value as? String == "tide")
        try checkClock(app)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Start after Back, still \(still)")
        try app.performAccessibilityAuditAtAnyScale()
    }

    @Test(arguments: [false, true])
    func `The shelf opens a heavy offline document and returns to its pin`(still: Bool) throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launchArguments += ["-uitest-start", "YES", "-uitest-heavy-pin", "YES"]
        if still { app.launchArguments.append("-uitest-still") }
        app.launch()
        defer { app.terminate() }
        let pin = app.buttons["shelf-4"]
        try #require(pin.waitForExistence(timeout: 8))
        #expect(pin.value as? String == "Closed")
        #expect(!app.webViews.firstMatch.exists)
        pin.click()
        let title = app.webViews.firstMatch.staticTexts["Winter in the tide pools"].firstMatch
        try #require(title.waitForExistence(timeout: 10))
        try #require(app.buttons["reverseShelf"].waitForNonExistence(timeout: 4))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: still ? "Still article" : "Shelf article")
        try app.performAccessibilityAuditAtAnyScale()
        let back = app.buttons["Back"].firstMatch
        try #require(back.isEnabled)
        back.click()
        try #require(pin.waitForExistence(timeout: 5))
        try #require(app.buttons["reverseShelf"].waitForNonExistence(timeout: 4))
        #expect(pin.value as? String == "Open")
        #expect(!title.exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: still ? "Still return" : "Shelf return")
    }

    @Test(arguments: Appearance.allCases)
    func `Start Page is reachable from an open document and keeps its tab`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments.append("-uitest-start")
        app.launch()
        defer { app.terminate() }
        let pin = app.buttons["shelf-4"]
        let search = app.textFields["startSearch"]
        try #require(pin.waitForExistence(timeout: 8))
        // An earlier test can leave another size, and the audit then samples the date's edges as low contrast.
        let restore = try app.sizeDocumentForAudit()
        defer { restore() }
        pin.click()
        try #require(app.staticTexts["Saved page"].waitForExistence(timeout: 6))
        try #require(app.buttons["reverseShelf"].waitForNonExistence(timeout: 4))
        let home = app.buttons["Show Start Page"]
        try #require(home.isEnabled)
        home.click()
        try #require(search.waitForExistence(timeout: 5))
        #expect(pin.value as? String == "Open")
        pin.click()
        try #require(app.staticTexts["Saved page"].waitForExistence(timeout: 5))
        try #require(app.buttons["reverseShelf"].waitForNonExistence(timeout: 4))
        app.typeKey("s", modifierFlags: .command)
        try #require(home.waitForNonExistence(timeout: 4))
        app.typeKey("h", modifierFlags: [.control, .command])
        try #require(search.waitForExistence(timeout: 5))
        #expect(pin.value as? String == "Open")
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Start shortcut, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
    }

    @Test func `General settings resize the visible shelf and can turn off magnification`() throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launchArguments.append("-uitest-start")
        app.launch()
        defer { app.terminate() }
        let pin = app.buttons["shelf-1"]
        try #require(pin.waitForExistence(timeout: 8))
        let original = pin.frame.width
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["General"]
        try #require(settings.waitForExistence(timeout: 5))
        settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -360)
        let size = settings.descendants(matching: .any)["shelfSize"].firstMatch
        try #require(size.waitForExistence(timeout: 4))
        size.click()
        let large = app.menuItems["Large"].firstMatch
        try #require(large.waitForExistence(timeout: 3))
        large.click()
        let magnification = settings.descendants(matching: .any)["shelfMagnification"].firstMatch
        magnification.click()
        let off = app.menuItems["Off"].firstMatch
        try #require(off.waitForExistence(timeout: 3))
        off.click()
        app.typeKey("w", modifierFlags: .command)
        try #require(settings.waitForNonExistence(timeout: 4))
        try #require(pin.waitForExistence(timeout: 4))
        let resized = pin.frame.width
        #expect(resized > original)
        pin.hover()
        #expect(pin.frame.width == resized)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Large shelf")
        try app.performAccessibilityAuditAtAnyScale()
    }

    @Test func `Drag a pin to another place, then off the shelf to remove it`() throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launchArguments += ["-uitest-start", "YES", "-uitest-closed-pins", "YES"]
        app.launch()
        defer { app.terminate() }
        let first = app.buttons["shelf-1"]
        try #require(first.waitForExistence(timeout: 8))
        let pins = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'shelf-'"))
        let count = pins.count
        let moved = first.label
        let second = app.buttons["shelf-2"].label
        let center = CGVector(dx: 0.5, dy: 0.5)
        first.coordinate(withNormalizedOffset: center)
            .click(forDuration: 0.2, thenDragTo: app.buttons["shelf-3"].coordinate(withNormalizedOffset: center))
        #expect(first.wait(for: \.label, toEqual: second, timeout: 4))
        #expect(app.buttons["shelf-3"].label == moved && pins.count == count)
        // The keyboard ring stays away until a key is pressed.
        #expect(!pins.allElementsBoundByIndex.contains { $0.isSelected })
        app.typeKey(.rightArrow, modifierFlags: [])
        #expect(pins.allElementsBoundByIndex.contains { $0.isSelected })
        // The sidebar shows the same order.
        #expect(app.buttons["tab-3"].label.contains(moved))
        #expect(!app.webViews.firstMatch.exists)

        let third = app.buttons["shelf-3"].coordinate(withNormalizedOffset: center)
        third.click(
            forDuration: 0.2, thenDragTo: third.withOffset(CGVector(dx: 0, dy: -160)), withVelocity: .default,
            thenHoldForDuration: 0.4)
        #expect(app.buttons["shelf-\(count)"].waitForNonExistence(timeout: 4))
        #expect(!pins.allElementsBoundByIndex.contains { $0.label == moved || $0.isSelected })
        #expect(!app.webViews.firstMatch.exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Pin removed")
        try app.performAccessibilityAuditAtAnyScale()
    }

    @Test(arguments: Appearance.allCases)
    func `Edit a pin's address from the shelf and refuse one that is not a website`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-start", "YES", "-uitest-closed-pins", "YES"]
        app.launch()
        defer { app.terminate() }
        let shelf = app.buttons["shelf-4"]
        try #require(shelf.waitForExistence(timeout: 8))
        shelf.rightClick()
        let edit = app.menuItems["Edit Pin…"].firstMatch
        try #require(edit.waitForExistence(timeout: 4))
        edit.click()
        let address = app.textFields["pinAddress"]
        try #require(address.waitForExistence(timeout: 4))
        address.click()
        app.typeKey("a", modifierFlags: .command)
        address.enter("not a website")
        #expect(app.staticTexts["Check the address and try again."].waitForExistence(timeout: 4))
        #expect(!app.buttons["Save"].firstMatch.isEnabled)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Pin address refused \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey("a", modifierFlags: .command)
        address.typeText("garden.example")
        app.typeKey(.return, modifierFlags: [])
        try #require(address.waitForNonExistence(timeout: 4))
        #expect(shelf.wait(for: \.label, toEqual: "Garden", timeout: 4))
        #expect(shelf.value as? String == "Closed" && !app.webViews.firstMatch.exists)
    }

    @Test func `Empty shelf and local rejection of unsafe input`() throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launch()
        defer { app.terminate() }
        let search = app.textFields["startSearch"]
        try #require(search.waitForExistence(timeout: 8))
        #expect(!app.buttons["shelf-1"].exists)
        app.typeKey("l", modifierFlags: .command)
        search.typeText("file///test")
        try #require(search.value as? String == "file///test")
        search.typeKey(.return, modifierFlags: [])
        #expect(app.staticTexts["Check the address and try again."].waitForExistence(timeout: 4))
        #expect(!app.webViews.firstMatch.exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Start empty")
        try app.performAccessibilityAuditAtAnyScale()
    }

    @Test func `Search and shelf remain accessible across changes of focus and sidebar visibility`() throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launchArguments += ["-uitest-hidden", "-uitest-start"]
        app.launch()
        defer { app.terminate() }
        let search = app.textFields["startSearch"]
        try #require(search.waitForExistence(timeout: 8))
        try #require(search.isEnabled && search.isHittable)
        #expect(search.label == "Search or enter address")
        app.typeText("shore")
        try #require(search.value as? String == "shore")
        app.typeKey(.escape, modifierFlags: [])
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.downArrow, modifierFlags: [])
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey("s", modifierFlags: .command)
        try #require(app.buttons["New tab"].waitForExistence(timeout: 4))
        try app.performAccessibilityAuditAtAnyScale()
    }

    @Test func `Reach the last pin and submit a search`() throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launchArguments += ["-uitest-start", "-uitest-more-pins"]
        app.launch()
        defer { app.terminate() }
        let next = app.buttons["Next pins"]
        try #require(next.waitForExistence(timeout: 8))
        for _ in 0..<5 where next.isEnabled { next.click() }
        #expect(app.buttons["shelf-17"].exists)
        app.buttons["Previous pins"].click()
        #expect(!app.buttons["shelf-17"].exists)
        let search = app.textFields["startSearch"]
        search.click()
        let command = app.textFields["commandSearch"]
        try #require(command.waitForExistence(timeout: 4))
        command.enter("tide pools")
        command.typeKey(.return, modifierFlags: [])
        let site = app.staticTexts.matching(NSPredicate(format: "value == %@", "www.google.com")).firstMatch
        #expect(site.waitForExistence(timeout: 4))
    }
}

/// Measures a fresh start page using the system launch metric.
// XCTest constructs cases outside the main actor. Only the launch itself requires the main actor.
nonisolated final class StartPageLaunchTests: XCTestCase {
    /// Records time to display the first frame and finish launch work.
    @MainActor func testLaunch() {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication.freshPlume(article: false).launch()
        }
    }
}
