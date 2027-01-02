import Testing
import XCUIAutomation

/// Exercises pinning and reopening an offline page from the keyboard.
@MainActor struct TabsUITests {
    @Test(arguments: Appearance.allCases)
    func editPin(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-start", "YES", "-uitest-closed-pins", "YES"]
        app.launch()
        defer { app.terminate() }
        let row = app.buttons["tab-4"]
        let shelf = app.buttons["shelf-4"]
        try #require(row.waitForExistence(timeout: 8))
        let original = shelf.label
        let name = app.textFields["pinName"]
        func open() throws {
            row.rightClick()
            let edit = app.menuItems["Edit Pin…"].firstMatch
            try #require(edit.waitForExistence(timeout: 4))
            edit.click()
            try #require(name.waitForExistence(timeout: 4))
        }
        try open()
        name.click()
        name.typeText("Atlas")
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Pin editor \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.return, modifierFlags: [])
        try #require(name.waitForNonExistence(timeout: 4))
        #expect(row.label.contains("Atlas") && shelf.label == "Atlas")
        #expect(shelf.value as? String == "Closed")
        try open()
        app.buttons["Reset"].firstMatch.click()
        app.typeKey(.escape, modifierFlags: [])
        try #require(name.waitForNonExistence(timeout: 4))
        #expect(shelf.label == "Atlas")
        try open()
        app.buttons["Reset"].firstMatch.click()
        app.typeKey(.return, modifierFlags: [])
        try #require(name.waitForNonExistence(timeout: 4))
        #expect(shelf.label == original)
    }

    @Test func `The hover card waits for the pointer and closes its tab`() async throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launchArguments += ["-uitest-sidebar", "YES", "-uitest-tab-picture", "YES"]
        app.launch()
        defer { app.terminate() }
        let pin = app.buttons["tab-1"]
        let other = app.buttons["tab-2"]
        let close = app.buttons["hover-close"]
        let rows = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "tab-[0-9]+"))
        try #require(pin.waitForExistence(timeout: 8))
        other.click()
        try #require(other.wait(for: \.isSelected, toEqual: true, timeout: 5))
        let count = rows.count
        pin.hover()
        try #require(close.waitForExistence(timeout: 5))
        // The button keeps its own size, so assistive tools find it where it is drawn.
        #expect(close.frame.width < 60)
        close.click()
        #expect(close.waitForNonExistence(timeout: 5))
        // A pin closes its page and stays.
        #expect(pin.label.contains("Closed") && rows.count == count)

        let row = app.buttons["tab-\(count)"]
        let title = row.label
        row.hover()
        try #require(close.waitForExistence(timeout: 5))
        close.hover()
        // Longer than the time the card waits after the pointer leaves the tab.
        try await Task.sleep(for: .milliseconds(600))
        try #require(close.exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Hover card close")
        close.click()
        #expect(close.waitForNonExistence(timeout: 5))
        #expect(rows.count == count - 1 && !rows.allElementsBoundByIndex.contains { $0.label == title })
        #expect(app.buttons.matching(NSPredicate(format: "isSelected == true")).firstMatch.exists)
    }

    @Test(arguments: Appearance.allCases)
    func sidebarPicture(appearance: Appearance) async throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-sidebar", "YES", "-uitest-tab-picture", "YES"]
        app.launch()
        defer { app.terminate() }
        let row = app.buttons["tab-1"]
        try #require(row.waitForExistence(timeout: 8))
        try #require(app.webViews.firstMatch.staticTexts["Winter in the tide pools"].waitForExistence(timeout: 10))
        row.click()
        try #require(row.wait(for: \.isSelected, toEqual: true, timeout: 5))
        try #require(app.webViews.firstMatch.staticTexts["Field Notes Mail"].waitForExistence(timeout: 10))
        let other = app.buttons["tab-2"]
        other.click()
        try #require(other.wait(for: \.isSelected, toEqual: true, timeout: 5))
        try #require(app.webViews.firstMatch.staticTexts["Field Notes Calendar"].waitForExistence(timeout: 10))
        let window = app.windows.firstMatch
        #expect(try hasPicture(window.screenshot(), color: .calendar))
        #expect(try !hasPicture(window.screenshot(), color: .mail))
        row.hover()
        #expect(try await waitForPicture(window, color: .mail))
        let shot = window.screenshot()
        Attachment.record(shot.image, named: "Sidebar picture \(appearance)")
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)).hover()
        try await Task.sleep(for: .milliseconds(400))
        #expect(try !hasPicture(window.screenshot(), color: .mail))
        app.showAllTabs()
        let card = app.buttons["overview-card-1"]
        let selectedCard = app.buttons["overview-card-2"]
        try #require(card.waitForExistence(timeout: 4))
        try #require(selectedCard.waitForExistence(timeout: 4))
        #expect(card.label.contains("Mail"))
        #expect(selectedCard.label.contains("Calendar"))
        #expect(try await waitForPicture(card, color: .mail))
        #expect(try await waitForPicture(selectedCard, color: .calendar))
        let grid = window.screenshot()
        Attachment.record(grid.image, named: "All tabs picture \(appearance)")
        app.typeKey(.escape, modifierFlags: [])
        try #require(card.waitForNonExistence(timeout: 4))
        #expect(try !hasPicture(window.screenshot(), color: .mail))
        try app.performAccessibilityAuditAtAnyScale()
    }

    private enum PictureColor { case mail, calendar }

    private func waitForPicture(_ element: XCUIElement, color: PictureColor) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(8)
        repeat {
            if try hasPicture(element.screenshot(), color: color) { return true }
            try await Task.sleep(for: .milliseconds(250))
        } while .now < deadline
        return false
    }

    private func hasPicture(_ shot: XCUIScreenshot, color expected: PictureColor) throws -> Bool {
        // Read in sRGB, because a display with more colors changes the numbers of the same green.
        let picture = try #require(shot.pixels)
        var matches = 0
        for y in stride(from: 0, to: picture.height, by: 12) {
            for x in stride(from: 0, to: picture.width, by: 12) {
                let color = picture[x, y]
                let matchingColor =
                    switch expected {
                    case .mail: color.red > 0.75 && color.blue > 0.75 && color.green < 0.4
                    case .calendar: color.green > 0.75 && color.red < 0.4 && color.blue < 0.4
                    }
                if matchingColor { matches += 1 }
                if matches >= 12 { return true }
            }
        }
        return false
    }

    @Test func `Numbers switch open pins and articles from the keyboard without reopening closed pins`() throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launchArguments += ["-uitest-sidebar", "YES"]
        app.launch()
        defer { app.terminate() }
        try #require(app.buttons["tab-7"].waitForExistence(timeout: 10))
        for (key, row) in [("1", 1), ("2", 2), ("3", 3), ("9", 11), ("4", 7)] {
            app.typeKey(key, modifierFlags: .command)
            let tab = app.buttons["tab-\(row)"]
            try #require(tab.wait(for: \.isSelected, toEqual: true, timeout: 5))
        }
        for row in 4...6 { #expect(app.buttons["tab-\(row)"].label.contains("Closed")) }
        let menu = app.menuBars.menuBarItems["Tabs"]
        menu.click()
        let submenu = menu.menuItems["Switch to tab"]
        try #require(submenu.waitForExistence(timeout: 4))
        submenu.hover()
        // Pins use their saved display names, and the article is an actual open entry.
        try #require(submenu.menuItems["Winter in the tide pools"].waitForExistence(timeout: 4))
        #expect(!submenu.menuItems["Tab 1"].exists)
        #expect(!submenu.menuItems["Maps"].exists)
        #expect(!submenu.menuItems["Stays"].exists)
        #expect(!submenu.menuItems["Trains"].exists)
        app.typeKey(.escape, modifierFlags: [])
    }

    @Test(arguments: Appearance.allCases)
    func `Choose another card by keyboard without exposing private page content`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-sidebar", "YES"]
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.staticTexts["Winter in the tide pools"].waitForExistence(timeout: 10))
        let menu = app.menuBars.menuBarItems["Tabs"]
        menu.click()
        let overview = menu.menuItems["All tabs"].firstMatch
        try #require(overview.waitForExistence(timeout: 4) && overview.isEnabled)
        Attachment.record(overview.screenshot().image, named: "Localized All tabs shortcut, \(appearance)")
        app.typeKey(.escape, modifierFlags: [])
        app.showAllTabs()
        let selected = app.buttons["overview-card-1"]
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "All tabs shortcut, \(appearance)")
        try #require(selected.waitForExistence(timeout: 4))
        #expect(selected.label.contains("Winter in the tide pools"))
        let labels = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "overview-card-"))
            .allElementsBoundByIndex.map(\.label)
        for closed in ["Mail", "Calendar", "Music", "Maps", "Stays", "Trains"] {
            #expect(!labels.contains { $0.contains(closed) })
        }
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        try #require(selected.waitForNonExistence(timeout: 4))
        #expect(app.buttons["tab-8"].isSelected)
        app.typeKey("n", modifierFlags: [.command, .shift])
        try #require(app.descendants(matching: .any)["privateWindow"].firstMatch.waitForExistence(timeout: 5))
        // The names below can only leak from a page that is really open.
        try app.openPrivatePage()
        app.showAllTabs()
        let card = app.buttons["private-card-1"]
        try #require(card.waitForExistence(timeout: 4))
        #expect(!card.label.contains("tidewater"))
        #expect(!card.label.contains("Winter"))
        #expect(!app.buttons["overview-card-1"].exists)
        app.typeKey(.escape, modifierFlags: [])
        try #require(card.waitForNonExistence(timeout: 4))
    }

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
        // Both fixture windows have multiple tabs. Return to the first window explicitly.
        app.typeKey("w", modifierFlags: [.shift, .command])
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

    /// A click inside a hover reveal must not turn it into a keyboard reveal.
    @Test(arguments: Appearance.allCases)
    func hoverExit(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-sidebar", "YES", "-uitest-hidden", "YES"]
        app.launch()
        defer { app.terminate() }
        let page = app.webViews.firstMatch
        try #require(page.staticTexts["Winter in the tide pools"].waitForExistence(timeout: 10))
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        let window = app.windows.firstMatch
        let center = window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6))
        let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: 9, dy: 0))
        let address = app.textFields["address"]
        center.hover()
        try #require(address.waitForNonExistence(timeout: 4))
        edge.hover()
        let footer = app.buttons["New tab"].firstMatch
        try #require(footer.wait(for: \.isHittable, toEqual: true, timeout: 4))
        let blank = footer.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: -40))
        try #require(blank.screenPoint.y > app.buttons["tab-11"].frame.maxY)
        blank.click()
        try #require(address.exists)
        Attachment.record(window.screenshot().image, named: "Blank click, \(appearance)")
        center.hover()
        let dismissed = address.waitForNonExistence(timeout: 4)
        Attachment.record(window.screenshot().image, named: "After exit, \(appearance)")
        try #require(dismissed)

        edge.hover()
        let row = app.buttons["tab-8"]
        try #require(row.wait(for: \.isHittable, toEqual: true, timeout: 4))
        row.hover()
        let card = app.buttons["hover-close"]
        try #require(card.waitForExistence(timeout: 4))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).click()
        try #require(page.staticTexts["How sea stars heal"].waitForExistence(timeout: 8))
        try #require(card.waitForNonExistence(timeout: 4))
        try #require(address.exists)
        center.hover()
        try #require(address.waitForNonExistence(timeout: 4))

        edge.hover()
        try #require(address.waitForExistence(timeout: 4))
        address.click()
        try #require(!(address.value as? String ?? "").isEmpty)
        center.hover()
        try #require(address.waitForNonExistence(timeout: 4))
        edge.hover()
        try #require(address.waitForExistence(timeout: 4))
        #expect(app.staticTexts["stars.example"].waitForExistence(timeout: 4))
        app.buttons["spaceMenu"].click()
        let manage = app.buttons["manageSpaces"]
        try #require(manage.waitForExistence(timeout: 4))
        center.hover()
        try #require(manage.isHittable && address.exists)
        app.typeKey(.escape, modifierFlags: [])
        try #require(manage.waitForNonExistence(timeout: 4))
        #expect(address.waitForNonExistence(timeout: 4))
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
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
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
        app.typeKey("s", modifierFlags: .command)
        try #require(address.waitForNonExistence(timeout: 4))
        let wide = viewport.frame
        #expect(abs(wide.width - fixed.width - 248) < 2)
        #expect(abs(wide.width - window.frame.width) < 2)
        Attachment.record(window.screenshot().image, named: "Hidden, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        let start = ContinuousClock.now
        edge.hover()
        try #require(address.waitForExistence(timeout: 4))
        try checkHeader("Show Sidebar")
        #expect(viewport.frame == wide)
        #expect(article.exists)
        Attachment.record(String(describing: start.duration(to: .now)), named: "Hover including automation")
        Attachment.record(window.screenshot().image, named: "Floating, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        center.hover()
        try #require(address.waitForNonExistence(timeout: 4))
        #expect(viewport.frame == wide)
        app.typeKey("s", modifierFlags: .command)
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

    /// The rail stays the rail after it is hidden, revealed over the page and shown again.
    @Test(arguments: Appearance.allCases)
    func sidebarRail(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-sidebar")
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let article = app.webViews.firstMatch.staticTexts["Winter in the tide pools"]
        try #require(article.waitForExistence(timeout: 10))
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        let viewport = window.scrollViews.containing(.webView, identifier: nil).firstMatch
        let full = viewport.frame
        let address = app.textFields["address"]
        let tile = app.buttons["railAddress"]
        let center = window.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6))
        let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: 9, dy: 0))
        func view(_ command: String) throws {
            app.menuBars.menuBarItems["View"].click()
            let item = app.menuItems[command].firstMatch
            try #require(item.waitForExistence(timeout: 4))
            item.click()
            center.hover()
        }
        try view("Show Icons Only")
        try #require(tile.waitForExistence(timeout: 4))
        try #require(address.waitForNonExistence(timeout: 4))
        let rail = viewport.frame
        #expect(abs(window.frame.width - rail.width - 76) < 2)
        #expect(article.exists)
        // Every destination keeps its name and stays inside the column.
        for index in 1...8 {
            let tab = app.buttons["tab-\(index)"]
            try #require(tab.exists)
            #expect(!tab.label.isEmpty)
            #expect(tab.frame.minX >= window.frame.minX && tab.frame.maxX <= rail.minX + 1)
        }
        #expect(app.buttons["tab-1"].label.contains("Mail"))
        app.buttons["tab-8"].click()
        try #require(app.buttons["tab-8"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.buttons["tab-7"].click()
        try #require(article.waitForExistence(timeout: 8))
        center.hover()
        try #require(app.helpTags.firstMatch.waitForNonExistence(timeout: 3))
        Attachment.record(window.screenshot().image, named: "Rail, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        // The address opens the full panel over the page. Its button goes back to the icons.
        tile.click()
        try #require(address.waitForExistence(timeout: 4))
        #expect(viewport.frame == rail)
        Attachment.record(window.screenshot().image, named: "Panel over the rail, \(appearance)")
        app.buttons["Show Icons Only"].click()
        try #require(address.waitForNonExistence(timeout: 4))
        try #require(tile.waitForExistence(timeout: 4))
        app.buttons["Hide Sidebar"].click()
        try #require(tile.waitForNonExistence(timeout: 4))
        #expect(abs(viewport.frame.width - window.frame.width) < 2)
        center.hover()
        edge.hover()
        try #require(address.waitForExistence(timeout: 4))
        app.buttons["Show Sidebar"].click()
        try #require(tile.waitForExistence(timeout: 4))
        #expect(address.waitForNonExistence(timeout: 4))
        #expect(viewport.frame == rail)
        try view("Show Full Sidebar")
        try #require(address.waitForExistence(timeout: 4))
        #expect(viewport.frame == full)
    }

    /// The pointer, a double-click and the arrow keys move the same edge, and a new launch keeps the result.
    @Test func sidebarEdge() throws {
        let app = XCUIApplication.freshPlume()
        app.launchArguments += ["-uitest-sidebar", "YES"]
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let edge = app.sliders["sidebarEdge"]
        let address = app.textFields["address"]
        let tile = app.buttons["railAddress"]
        try #require(edge.waitForExistence(timeout: 10))
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        let viewport = window.scrollViews.containing(.webView, identifier: nil).firstMatch
        try #require(viewport.waitForExistence(timeout: 8))
        var column: CGFloat { window.frame.width - viewport.frame.width }
        func pull(to x: CGFloat) {
            let start = edge.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.click(forDuration: 0.2, thenDragTo: start.withOffset(CGVector(dx: x - column, dy: 0)))
        }
        func settles(at width: CGFloat) -> Bool {
            for _ in 0..<20 {
                if abs(column - width) < 6 { return true }
                Thread.sleep(forTimeInterval: 0.1)
            }
            return false
        }
        #expect(settles(at: 248))
        pull(to: 320)
        #expect(settles(at: 320))
        #expect(address.exists)
        Attachment.record(window.screenshot().image, named: "Wide sidebar")
        pull(to: 90)
        #expect(settles(at: 76))
        try #require(tile.waitForExistence(timeout: 4))
        edge.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleClick()
        try #require(address.waitForExistence(timeout: 4))
        // Coming back keeps the width from before.
        #expect(settles(at: 320))
        pull(to: 210)
        #expect(settles(at: 210))
        #expect(address.exists)
        Attachment.record(window.screenshot().image, named: "Narrow sidebar")
        try app.performAccessibilityAuditAtAnyScale()
        pull(to: 5)
        #expect(settles(at: 0))
        // At the window's edge the pointer opens the sidebar over the page, with an edge of its own.
        viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)).hover()
        #expect(edge.waitForNonExistence(timeout: 4))
    }

    @Test func rememberedSidebar() throws {
        let app = XCUIApplication.freshPlume()
        app.launchArguments += ["-uitest-sidebar", "YES", "-uitest-remember", "YES"]
        let address = app.textFields["address"]
        let tile = app.buttons["railAddress"]
        func choose(_ command: String) throws {
            app.menuBars.menuBarItems["View"].click()
            let item = app.menuItems[command].firstMatch
            try #require(item.waitForExistence(timeout: 4))
            item.click()
        }
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.waitForExistence(timeout: 10))
        // An earlier run may have left any of the three sizes, and a pointer at the edge would open the hidden one.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)).hover()
        if !tile.waitForExistence(timeout: 2) {
            if !address.exists {
                try choose("Show Full Sidebar")
                try #require(address.waitForExistence(timeout: 4))
            }
            try choose("Show Icons Only")
        }
        try #require(tile.waitForExistence(timeout: 4))
        app.typeKey("q", modifierFlags: .command)
        try #require(app.wait(for: .notRunning, timeout: 8))
        app.launch()
        try #require(tile.waitForExistence(timeout: 10))
        #expect(!address.exists)
        try choose("Show Full Sidebar")
        try #require(address.waitForExistence(timeout: 4))
        app.typeKey("q", modifierFlags: .command)
        try #require(app.wait(for: .notRunning, timeout: 8))
        app.launch()
        #expect(address.waitForExistence(timeout: 10))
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
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        try #require(stay.waitForNonExistence(timeout: 5))
        #expect(app.webViews.firstMatch.staticTexts["Winter in the tide pools"].waitForExistence(timeout: 4))
    }

    /// A password-protected site gets a native question, which starts in the name field.
    @Test(arguments: Appearance.allCases)
    func signInQuestion(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-sidebar", "-uitest-question", "-uitest-signin"]
        app.launch()
        defer { app.terminate() }
        let password = app.secureTextFields["Password"]
        try #require(password.waitForExistence(timeout: 10))
        let send = app.buttons["Sign in"]
        #expect(!send.isEnabled)
        app.typeText("reader")
        #expect(send.waitUntilReady())
        app.typeKey(.tab, modifierFlags: [])
        app.typeText("offline")
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Sign in, \(appearance)")
        // While a field here has the keyboard, the audit reports one parent mismatch that names no element.
        // Every finding about a real element still fails.
        try app.performAccessibilityAuditAtAnyScale { $0.auditType == .parentChild && $0.element == nil }
        app.typeKey(.return, modifierFlags: [])
        #expect(password.waitForNonExistence(timeout: 5))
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
        app.typeKey("s", modifierFlags: .command)
        #expect(!app.textFields["address"].exists)
        #expect(choice.frame == frame)
        #expect(site.exists)
        Attachment.record(window.screenshot().image, named: "Question, hidden")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        try #require(choice.waitForNonExistence(timeout: 5))
        #expect(!app.staticTexts["Camera on"].exists)
    }

    @Test func pinAfterWindowClose() throws { try verifyPin(closeWindow: true) }

    @Test func pinAfterQuit() throws { try verifyPin(closeWindow: false) }

    private func verifyPin(closeWindow: Bool) throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launchArguments += ["-uitest-session", UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let search = app.textFields["startSearch"]
        try #require(search.waitForExistence(timeout: 8))
        app.typeKey("l", modifierFlags: .command)
        search.typeText("tidewater.example")
        search.typeKey(.return, modifierFlags: [])
        let title = app.webViews.firstMatch.staticTexts["Winter in the tide pools"]
        try #require(title.waitForExistence(timeout: 8))
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.offersTabCommand("Unpin tab"))
        if closeWindow {
            app.typeKey("w", modifierFlags: [.shift, .command])
            try #require(app.windows.firstMatch.waitForNonExistence(timeout: 5))
        }
        app.typeKey("q", modifierFlags: .command)
        try #require(app.wait(for: .notRunning, timeout: 8))
        app.launch()
        let pin = app.buttons["shelf-1"]
        try #require(pin.waitForExistence(timeout: 8))
        #expect(pin.value as? String == "Closed")
        #expect(pin.label == "Winter in the tide pools")
        let row = app.buttons["tab-1"]
        try #require(row.waitForExistence(timeout: 5))
        #expect(row.label.contains("Winter in the tide pools"))
        row.hover()
        #expect(!app.buttons["close-tab-1"].exists)
        #expect(!app.webViews.firstMatch.exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Restored closed pin")
        row.click()
        #expect(title.waitForExistence(timeout: 8))
        #expect(app.offersTabCommand("Unpin tab", timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        try #require(search.waitForExistence(timeout: 6))
        app.typeKey("w", modifierFlags: .command)
        try #require(app.windows.firstMatch.waitForNonExistence(timeout: 5))
        app.typeKey("q", modifierFlags: .command)
        try #require(app.wait(for: .notRunning, timeout: 8))
    }

    /// A second window once opened without the pins and icons of the first.
    @Test(arguments: Appearance.allCases)
    func `Every window shows and changes the same pins`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-session", UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let search = app.textFields["startSearch"].firstMatch
        try #require(search.waitForExistence(timeout: 8))
        app.typeKey("l", modifierFlags: .command)
        search.typeText("tidewater.example")
        search.typeKey(.return, modifierFlags: [])
        try #require(app.webViews.firstMatch.staticTexts["Winter in the tide pools"].waitForExistence(timeout: 8))
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.offersTabCommand("Unpin tab"))
        app.typeKey("n", modifierFlags: .command)
        // The new window is in front and shows the pin closed, on its start page and in its sidebar.
        let pin = app.buttons["shelf-1"].firstMatch
        try #require(pin.waitForExistence(timeout: 8))
        #expect(app.windows.count == 2)
        #expect(pin.label == "Winter in the tide pools" && pin.value as? String == "Closed")
        let front = app.windows.containing(.button, identifier: "shelf-1").firstMatch
        try #require(front.buttons["tab-1"].waitForExistence(timeout: 5))
        Attachment.record(front.screenshot().image, named: "Second window \(appearance)")
        // Its own page opens here, while the other window keeps the one it had.
        // A lone pin reports the whole shelf as its frame, whose center is above the icon.
        pin.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).click()
        try #require(app.webViews.element(boundBy: 1).waitForExistence(timeout: 8))
        #expect(app.webViews.count == 2)
        // Unpinning in this window leaves both pages open as ordinary tabs, so no window has a pin.
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.offersTabCommand("Pin tab"))
        app.typeKey("w", modifierFlags: [.shift, .command])
        #expect(app.windows.element(boundBy: 1).waitForNonExistence(timeout: 5))
        #expect(app.webViews.firstMatch.staticTexts["Winter in the tide pools"].waitForExistence(timeout: 5))
        #expect(app.offersTabCommand("Pin tab"))
    }

    @Test func backgroundLinks() throws {
        let app = XCUIApplication.freshPlume()
        app.launchArguments += ["-uitest-upload", "YES"]
        app.launch()
        defer { app.terminate() }
        let link = app.webViews.firstMatch.links["Related article"]
        try #require(link.waitForExistence(timeout: 10))
        XCUIElement.perform(withKeyModifiers: .command) { link.click() }
        try #require(app.buttons["tab-2"].waitForExistence(timeout: 4))
        #expect(app.buttons["tab-1"].isSelected)
        link.rightClick()
        let item = app.menuItems["Open Link in New Tab"].firstMatch
        try #require(item.waitForExistence(timeout: 4))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Link menu")
        item.click()
        try #require(app.buttons["tab-3"].waitForExistence(timeout: 4))
        #expect(app.buttons["tab-1"].isSelected)
        #expect(!app.buttons["tab-4"].exists)
    }

    @Test func postReleaseTabs() throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launch()
        defer { app.terminate() }
        let search = app.textFields["startSearch"]
        let window = app.windows.firstMatch
        for keyboard in [false, true] {
            try #require(search.waitForExistence(timeout: 8))
            app.typeKey("l", modifierFlags: .command)
            search.typeText("garden.example")
            search.typeKey(.return, modifierFlags: [])
            try #require(app.staticTexts["Saved page"].waitForExistence(timeout: 5))
            if keyboard {
                app.typeKey("w", modifierFlags: .command)
            } else {
                let row = app.buttons["tab-1"]
                try #require(row.waitForExistence(timeout: 4))
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.6)).hover()
                row.hover()
                row.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).hover()
                let close = app.buttons["close-tab-1"]
                try #require(close.waitForExistence(timeout: 3))
                Attachment.record(window.screenshot().image, named: "Hover close")
                // Clicking the AX button directly scrolls the hovered row out from under the pointer.
                let point = close.frame
                try #require(point.width > 0 && point.height > 0 && window.frame.contains(point))
                try #require(abs(row.frame.midY - point.midY) < 2 && point.midX > row.frame.midX)
                window.coordinate(withNormalizedOffset: .zero).withOffset(
                    CGVector(dx: point.midX - window.frame.minX, dy: point.midY - window.frame.minY)
                ).click()
            }
            try #require(search.waitForExistence(timeout: 5))
        }
        app.typeKey("w", modifierFlags: .command)
        #expect(window.waitForNonExistence(timeout: 5))
    }

    @Test func hiddenIdentity() throws {
        let app = XCUIApplication.freshPlume()
        app.launchArguments.append("-uitest-navigation")
        app.launch()
        defer { app.terminate() }
        let address = app.textFields["address"]
        try #require(address.waitForExistence(timeout: 8))
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)).hover()
        app.typeKey("s", modifierFlags: .command)
        try #require(address.waitForNonExistence(timeout: 4))
        // A narrow card shows the warning as a symbol with the same name.
        let warning = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ OR value == %@", "Not secure", "Not secure")
        ).firstMatch
        for host in ["garden.example", "tidewater.example"] {
            app.typeKey("l", modifierFlags: .command)
            try #require(address.waitForExistence(timeout: 4))
            address.typeText(host)
            address.typeKey(.return, modifierFlags: [])
            try #require(address.waitForNonExistence(timeout: 4))
            let identity = app.staticTexts.matching(NSPredicate(format: "value == %@", host)).firstMatch
            #expect(!identity.waitForExistence(timeout: 1))
            #expect(!warning.exists)
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Unobstructed page")
            app.typeKey("s", modifierFlags: .command)
            try #require(identity.waitForExistence(timeout: 3))
            #expect(warning.exists)
            app.typeKey("s", modifierFlags: .command)
            try #require(address.waitForNonExistence(timeout: 4))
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
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).click()
        try #require(app.helpTags.firstMatch.waitForNonExistence(timeout: 3))
        let photo = window.screenshot()
        Attachment.record(photo.image, named: "Sidebar, \(appearance)")
        #expect(
            appearance.matches(
                window.scrollViews.containing(.webView, identifier: nil).firstMatch.screenshot(),
                sampleLeadingPadding: true))
        try app.performAccessibilityAuditAtAnyScale()
        let source = app.buttons["tab-8"]
        try #require(source.label.contains("How sea stars heal"))
        let from = source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let edge = app.buttons["tab-2"].coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5))
        from.click(forDuration: 0.3, thenDragTo: edge)
        let moved = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "How sea stars heal")).firstMatch
        try #require(moved.waitForExistence(timeout: 5))
        #expect(moved.frame.minY < app.buttons["tab-5"].frame.minY)
        #expect(heading.exists)
        moved.click()
        try #require(app.offersTabCommand("Unpin tab", timeout: 5))
        for name in ["Pin tab", "Unpin tab", "Keep awake", "Allow sleep"] {
            #expect(!app.buttons[name].exists)
        }
        #expect(app.offersTabCommand("Keep awake"))
        moved.rightClick()
        let unpin = app.menuItems["Unpin tab"].firstMatch
        try #require(unpin.waitForExistence(timeout: 5))
        unpin.click()
        try #require(app.offersTabCommand("Pin tab", timeout: 5))
        moved.rightClick()
        let pin = app.menuItems["Pin tab"].firstMatch
        try #require(pin.waitForExistence(timeout: 5))
        pin.click()
        try #require(app.offersTabCommand("Unpin tab", timeout: 5))
        app.buttons["New tab"].click()
        try #require(app.offersTabCommand("Pin tab", timeout: 5))
        app.typeKey("k", modifierFlags: [.option, .command])
        try #require(app.offersTabCommand("Unpin tab", timeout: 5))
        #expect(app.buttons["tab-8"].label.contains("Winter in the tide pools"))
        #expect(!app.buttons["tab-12"].exists)
        #expect(!app.buttons["Downloads"].exists)
        app.menuBars.menuBarItems["Window"].click()
        app.menuItems["Downloads"].firstMatch.click()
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
        app.typeKey("9", modifierFlags: [.control, .command])
        app.typeKey(.downArrow, modifierFlags: [])
        try #require(app.staticTexts["stars.example"].waitForExistence(timeout: 5))
        let long = app.buttons["tab-12"]
        try #require(long.waitForExistence(timeout: 5))
        #expect(long.label.contains("A long title"))
        #expect(long.label.count < 200)
        let point = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5))
        // A row can exist far below the window. It has to come into the list and take a click.
        let window = app.windows.firstMatch.frame
        let row = app.buttons["tab-60"]
        func isInView() -> Bool { row.exists && window.contains(row.frame) && row.isHittable }
        try #require(!isInView())
        let start = ContinuousClock.now
        for _ in 0..<10 { point.scroll(byDeltaX: 0, deltaY: -160) }
        let elapsed = start.duration(to: .now)
        for _ in 0..<20 where !isInView() { point.scroll(byDeltaX: 0, deltaY: -60) }
        #expect(isInView())
        // The list lets go of rows far out of view.
        #expect(!long.exists || !window.contains(long.frame), "The list did not move.")
        Attachment.record(
            String(describing: elapsed), named: "Ten sidebar scrolls including automation")
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Long list")
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.offersTabCommand("Unpin tab", timeout: 5))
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

    /// The page of a chosen tab scrolls with Space at once, and the list only shows a ring for keyboard use.
    @Test(arguments: Appearance.allCases)
    func `A chosen tab gives its page the keyboard`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-sidebar", "YES"]
        app.launch()
        defer { app.terminate() }
        let long = app.webViews.firstMatch.staticTexts["Winter in the tide pools"].firstMatch
        let short = app.webViews.firstMatch.staticTexts["How sea stars heal"].firstMatch
        try #require(long.waitForExistence(timeout: 10))
        func scrollsWithSpace(_ way: Comment) throws {
            try #require(long.waitForExistence(timeout: 8), way)
            let start = long.frame.minY
            app.typeKey(.space, modifierFlags: [])
            var moved = false
            for _ in 0..<20 where !moved { moved = long.frame.minY < start - 50 }
            #expect(moved, way)
        }
        // The middle of a row holds its title. Its button spans the trailing controls.
        func press(_ row: String) {
            app.buttons[row].coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).click()
        }
        press("tab-8")
        try #require(short.waitForExistence(timeout: 8))
        press("tab-7")
        try #require(long.waitForExistence(timeout: 8))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Chosen tab, \(appearance)")
        try scrollsWithSpace("after a click")
        press("tab-7")
        try scrollsWithSpace("after a click on the open tab")
        app.typeKey("5", modifierFlags: .command)
        try #require(short.waitForExistence(timeout: 8))
        app.typeKey("4", modifierFlags: .command)
        try scrollsWithSpace("after Command-4")
        app.typeKey("9", modifierFlags: [.control, .command])
        app.typeKey(.downArrow, modifierFlags: [])
        try #require(short.waitForExistence(timeout: 8))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Tab list focus, \(appearance)")
        app.typeKey(.upArrow, modifierFlags: [])
        try #require(long.waitForExistence(timeout: 8))
        app.typeKey(.escape, modifierFlags: [])
        try scrollsWithSpace("after leaving the list")
        // The covered page must not scroll while a phrase is typed. Start from the top, once scrolling has settled.
        app.typeKey(.home, modifierFlags: [])
        var start = long.frame.minY
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.3)
            let now = long.frame.minY
            if now == start, now > 0 { break }
            start = now
        }
        try #require(start > 0)
        app.typeKey("t", modifierFlags: .command)
        let field = app.textFields["commandSearch"]
        try #require(field.waitForExistence(timeout: 4))
        app.enter("a b")
        #expect(field.value as? String == "a b")
        app.typeKey(.escape, modifierFlags: [])
        try #require(field.waitForNonExistence(timeout: 4))
        try #require(long.waitForExistence(timeout: 8))
        #expect(long.frame.minY == start)
        try scrollsWithSpace("after the command bar")
        app.typeKey("l", modifierFlags: .command)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        try scrollsWithSpace("after the address field")
        app.typeKey("f", modifierFlags: .command)
        let find = app.textFields["findOnPage"]
        try #require(find.waitForExistence(timeout: 4))
        app.typeKey(.escape, modifierFlags: [])
        try #require(find.waitForNonExistence(timeout: 4))
        try scrollsWithSpace("after Find")
    }

    @Test(arguments: Appearance.allCases)
    func `An idle article wakes when selected`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-sleep")
        app.launch()
        let heading = app.webViews.firstMatch.staticTexts["Flight feathers"]
        try #require(heading.waitForExistence(timeout: 8))
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.offersTabCommand("Unpin tab", timeout: 5))
        app.typeKey("t", modifierFlags: .command)
        try #require(app.offersTabCommand("Pin tab", timeout: 5))
        try #require(heading.waitForExistence(timeout: 8))
        app.typeKey("9", modifierFlags: [.control, .command])
        let sleeping = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Asleep")).firstMatch
        try #require(sleeping.waitForExistence(timeout: 8))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Asleep, \(appearance)")
        sleeping.click()
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Waking, \(appearance)")
        try #require(app.offersTabCommand("Unpin tab", timeout: 5))
        try #require(heading.waitForExistence(timeout: 8))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Awake, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
    }

    @Test(arguments: Appearance.allCases)
    func `A closed pin reopens in its window`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        let page = app.webViews.firstMatch
        try #require(page.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        app.typeKey("p", modifierFlags: [.option, .command])
        try #require(app.offersTabCommand("Unpin tab", timeout: 5))
        let pin = app.buttons["tab-1"]
        let close = app.buttons["close-tab-1"]
        #expect(!close.exists)
        pin.hover()
        try #require(close.waitForExistence(timeout: 5))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Close badge, \(appearance)")
        // The badge hangs over the pin’s top left corner.
        #expect(close.frame.maxX < pin.frame.midX && close.frame.maxY < pin.frame.midY)
        close.click()
        #expect(close.waitForNonExistence(timeout: 5) && pin.exists)
        try #require(page.waitForNonExistence(timeout: 5))
        try #require(app.buttons["Reopen pinned tab"].waitForExistence(timeout: 5))
        let picture = app.windows.firstMatch.screenshot()
        Attachment.record(picture.image, named: "Closed pin, \(appearance)")
        #expect(appearance.matches(picture))
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey("t", modifierFlags: [.shift, .command])
        try #require(page.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        #expect(app.offersTabCommand("Unpin tab"))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Open pin, \(appearance)")
        app.typeKey("t", modifierFlags: .command)
        try #require(app.offersTabCommand("Pin tab", timeout: 5))
        app.typeKey("9", modifierFlags: [.control, .command])
        let first = app.buttons["tab-1"]
        try #require(first.waitForExistence(timeout: 5))
        try app.performAccessibilityAuditAtAnyScale()
        first.click()
        try #require(app.offersTabCommand("Unpin tab", timeout: 5))
        #expect(app.windows.count == 1)
        try app.performAccessibilityAuditAtAnyScale()
    }
}
