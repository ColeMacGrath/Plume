import CoreGraphics
import Foundation
import Testing
import XCUIAutomation

/// The round buttons at the bottom, their strips and the cards they grow into.
@MainActor @Suite(.serialized, .endsPlume) struct TouchBarUITests {
    @Test func spaceEmojiKeepsItsColor() async throws {
        let app = try XCUIApplication.touchPlume(options: ["-uitest-emoji-spaces"])
        let button = app.buttons["Spaces"].firstMatch
        try #require(button.waitForExistence(timeout: 8))

        // The mask can cover the face while its rim and accessibility value stay correct.
        func yellowPixels() throws -> Int {
            let shot = button.screenshot()
            Attachment.record(shot.pngRepresentation, named: "Spaces.png")
            let pixels = try #require(shot.pixels)
            var count = 0
            for y in (pixels.height * 2 / 5)..<(pixels.height * 3 / 5) {
                for x in (pixels.width * 2 / 5)..<(pixels.width * 3 / 5) {
                    let color = pixels[x, y]
                    if color.red - color.blue > 0.3 && color.green > color.blue { count += 1 }
                }
            }
            return count
        }

        let original = try yellowPixels()
        try #require(original > 0)
        for _ in 0..<2 {
            try app.choose("🏦 Work", from: button)
            try app.choose("👱 Personal", from: button)
        }
        try app.openMore(over: "Search")
        app.buttons["Settings"].firstMatch.tap()
        let done = app.buttons["Done"].firstMatch
        try #require(done.waitForExistence(timeout: 8))
        done.tap()
        try #require(done.waitForNonExistence(timeout: 5))
        // The glass continues moving briefly after the sheet leaves the accessibility tree.
        try await Task.sleep(for: .seconds(1))
        #expect(button.value as? String == "👱 Personal")
        #expect(try yellowPixels() > original / 2)
    }

    /// Glass that goes back into a button once left its icons, a dot or a strange color on it.
    @Test func `A closed strip leaves nothing on the bar`() async throws {
        let app = try XCUIApplication.touchPlume(["birds.example"])
        let site = app.siteButton("birds.example"), spaces = app.buttons["Spaces"].firstMatch
        try #require(app.staticTexts["Flight feathers"].firstMatch.waitForExistence(timeout: 8))
        try await Task.sleep(for: .seconds(1))

        func pictures() throws -> [Pixels] {
            try [site, spaces, app.tabsButton].map { button in
                let shot = button.screenshot()
                Attachment.record(shot.pngRepresentation, named: "Button.png")
                return try #require(shot.pixels)
            }
        }

        let before = try pictures()
        try app.choose("Personal", from: spaces)
        try await Task.sleep(for: .seconds(1.5))
        try app.choose("Reload", from: site)
        try #require(app.buttons["Reload"].firstMatch.waitForNonExistence(timeout: 5))
        try await Task.sleep(for: .seconds(2))
        for (old, new) in zip(before, try pictures()) {
            try #require(old.width == new.width && old.height == new.height)
            var changed = 0
            for y in 0..<old.height {
                for x in 0..<old.width where abs(old[x, y].green - new[x, y].green) > 0.15 { changed += 1 }
            }
            #expect(changed < old.width * old.height / 100, "\(changed) of \(old.width * old.height) pixels changed")
        }
    }

    @Test func `A typed address opens in the same tab`() async throws {
        let app = try XCUIApplication.touchPlume()
        app.siteButton("Search").tap()
        let field = app.textFields["Search or enter address"].firstMatch
        try #require(field.waitForExistence(timeout: 5))
        // The keyboard never covers the field.
        let keyboard = app.keyboards.firstMatch
        if keyboard.waitForExistence(timeout: 5) { #expect(field.frame.maxY <= keyboard.frame.minY + 1) }
        field.typeText("birds.example\n")
        #expect(app.siteButton("birds.example").waitForExistence(timeout: 8))
        #expect(app.staticTexts["Flight feathers"].firstMatch.waitForExistence(timeout: 8))
        #expect(app.tabCount == 1)
    }

    @Test func `The address strip adds, closes and brings back a tab`() async throws {
        let app = try XCUIApplication.touchPlume(["birds.example"])
        try app.choose("New tab", from: app.siteButton("birds.example"))
        #expect(app.waitForTabs(2))
        if app.textFields["Search or enter address"].firstMatch.waitForExistence(timeout: 3) {
            app.buttons["Close"].firstMatch.tap()
        }
        try app.choose("Close tab", from: app.tabsButton)
        #expect(app.waitForTabs(1))
        #expect(app.siteButton("birds.example").waitForExistence(timeout: 8))
        try app.choose("Close tab", from: app.siteButton("birds.example"))
        let undo = app.buttons["Undo close"].firstMatch
        try #require(undo.waitForExistence(timeout: 5))
        undo.tap()
        #expect(app.siteButton("birds.example").waitForExistence(timeout: 8))
    }

    // This one replaces what was copied, so it is only there for a simulator, never for a person’s own device.
    #if targetEnvironment(simulator)
        @Test func `Copy address says so and offers the visit from then on`() async throws {
            let app = try XCUIApplication.touchPlume(["birds.example", "nests.example"])
            try app.choose("Copy address", from: app.siteButton("nests.example"))
            #expect(app.buttons["Copied"].firstMatch.waitForExistence(timeout: 4))
            #expect(app.siteButton("nests.example").waitForExistence(timeout: 8))
            // On another site, only the address that was really copied can lead back.
            try app.choose("Close tab", from: app.siteButton("nests.example"))
            try #require(app.waitForTabs(1))
            let birds = app.siteButton("birds.example")
            try #require(birds.waitForExistence(timeout: 12))
            birds.press(forDuration: 0.6)
            let visit = app.buttons["Visit copied site"].firstMatch
            try #require(visit.waitForExistence(timeout: 5))
            for title in ["Reload", "Share", "Copy address", "New tab", "More", "Close tab"] {
                #expect(app.buttons[title].firstMatch.exists, "No \(title)")
            }
            visit.tap()
            #expect(app.siteButton("nests.example").waitForExistence(timeout: 8))
            #expect(app.tabCount == 1)
        }
    #endif

    @Test func privateTabFromAddress() throws {
        let app = try XCUIApplication.touchPlume(["birds.example"])
        let site = app.siteButton("birds.example")
        site.press(forDuration: 0.6)
        let item = app.buttons["New tab"].firstMatch
        try #require(item.waitForExistence(timeout: 5))
        let slot = item.frame, button = site.frame
        let column = abs(app.buttons["Share"].firstMatch.frame.midX - slot.midX) < 4
        Attachment.record(app.screenshot().pngRepresentation, named: "Address strip.png")
        site.tap()
        try #require(item.waitForNonExistence(timeout: 5))
        let x = min(max(slot.midX, button.minX + 12), button.maxX - 12)
        // Cross the second threshold at New tab. A shallower diagonal goes through Close tab or More.
        let side: CGFloat = slot.midX > app.windowSize.width / 2 ? -74 : 74
        let end = column ? CGPoint(x: slot.midX + side, y: slot.midY) : CGPoint(x: slot.midX, y: button.midY - 210)
        app.drag(from: CGPoint(x: x, y: button.midY), to: end, hold: 0.6, velocity: .slow)
        try checkPrivate(app)
    }

    @Test func privateTabFromGrid() throws {
        let app = try XCUIApplication.touchPlume(["birds.example"])
        app.tabsButton.tap()
        let plus = app.buttons["New tab"].firstMatch
        try #require(plus.waitForExistence(timeout: 5))
        let button = plus.frame
        app.drag(
            from: CGPoint(x: button.midX, y: button.midY), to: CGPoint(x: button.midX, y: button.midY - 96),
            hold: 0.6, velocity: .slow)
        try checkPrivate(app)
    }

    private func checkPrivate(_ app: XCUIApplication) throws {
        let spaces = app.buttons.matching(NSPredicate(format: "label == 'Spaces' AND value == 'Private'")).firstMatch
        try #require(spaces.waitForExistence(timeout: 6))
        try #require(app.siteButton("Search").waitForExistence(timeout: 5))
        #expect(app.waitForTabs(1))
        Attachment.record(app.screenshot().pngRepresentation, named: "Private start.png")
        try app.choose("Personal", from: spaces)
        #expect(app.siteButton("birds.example").waitForExistence(timeout: 6))
    }

    @Test func `Close all tabs asks first`() async throws {
        let app = try XCUIApplication.touchPlume(["birds.example", "nests.example", "shore.example"])
        #expect(app.waitForTabs(3))
        /// Pulls Close tab on, past the item, until it means every tab.
        func pull() throws {
            let site = app.siteButton("shore.example")
            site.press(forDuration: 0.6)
            let close = app.buttons["Close tab"].firstMatch
            try #require(close.waitForExistence(timeout: 5))
            let item = close.frame, button = site.frame
            // Beside the buttons of an open iPhone Duo the items stand in a column, and the pull goes sideways.
            let isColumn = abs(app.buttons["Share"].firstMatch.frame.midX - item.midX) < 4
            site.tap()
            #expect(close.waitForNonExistence(timeout: 5))
            // A straight way from the button through the item and on.
            let x = min(max(item.midX, button.minX + 12), button.maxX - 12)
            let from = CGVector(dx: x - button.minX, dy: button.height / 2)
            let way = CGVector(dx: item.midX - x, dy: item.midY - button.midY)
            let start = site.coordinate(withNormalizedOffset: .zero).withOffset(from)
            let side: CGFloat = item.midX > app.windowSize.width / 2 ? -230 : 230
            let far = start.withOffset(
                isColumn
                    ? CGVector(dx: way.dx + side, dy: way.dy)
                    : CGVector(dx: way.dx * 2, dy: way.dy > 0 ? 230 : -230))
            start.press(forDuration: 0.6, thenDragTo: far, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        try pull()
        let question = app.alerts["Close all tabs?"]
        try #require(question.waitForExistence(timeout: 5))
        question.buttons["Cancel"].tap()
        #expect(app.waitForTabs(3))
        try pull()
        try #require(question.waitForExistence(timeout: 5))
        question.buttons["Close all tabs"].tap()
        #expect(app.waitForTabs(1))
    }

    @Test func `All tabs opens and closes a page from its card`() async throws {
        let app = try XCUIApplication.touchPlume(["birds.example", "nests.example"])
        app.tabsButton.tap()
        let done = app.buttons["Done"].firstMatch
        try #require(done.waitForExistence(timeout: 5))
        // The first one has not loaded yet, so it is named after its address.
        let card = app.buttons["Birds"].firstMatch
        #expect(card.exists && app.buttons["Flight feathers"].firstMatch.exists)
        #expect(app.buttons["Close Birds"].firstMatch.exists)
        try app.auditTouchScreen(bar: ["nests.example"])
        // Its middle. The button that closes it stands in the corner.
        card.tap()
        #expect(app.siteButton("birds.example").waitForExistence(timeout: 8))
        #expect(app.tabCount == 2)
        // The other page closes from its own button. This one stays, and the closed one can come back.
        app.tabsButton.tap()
        // Both show the same offline article by now, so they share a name. The newer one comes first.
        let closes = app.buttons.matching(NSPredicate(format: "label == 'Close Flight feathers'"))
        try #require(closes.element(boundBy: 1).waitForExistence(timeout: 5))
        closes.element(boundBy: 0).tap()
        try #require(closes.element(boundBy: 1).waitForNonExistence(timeout: 5))
        #expect(closes.count == 1)
        let undo = app.buttons["Undo close"].firstMatch
        try #require(undo.waitForExistence(timeout: 5))
        undo.tap()
        // The card returns to its place, and all tabs stay open. Its page sleeps, so it is named after its address.
        let returned = app.buttons["Nests"].firstMatch
        try #require(returned.waitForExistence(timeout: 5))
        #expect(app.buttons["Close Nests"].firstMatch.exists)
        returned.tap()
        #expect(app.siteButton("nests.example").waitForExistence(timeout: 8))
        #expect(app.waitForTabs(2))
    }

    @Test(arguments: Appearance.allCases)
    func gridSwipeAndSplit(appearance: Appearance) throws {
        #if targetEnvironment(simulator)
            let hinge: XCUIHinge? = if #available(iOS 27.1, *) { XCUIDevice.shared.hinge } else { nil }
            let original = hinge?.angle
            defer { if let original { hinge?.angle = original } }
            hinge?.angle = appearance == .light ? 0 : .pi
        #endif
        let app = try XCUIApplication.touchPlume(["birds.example", "nests.example"], appearance: appearance)
        app.tabsButton.tap()
        let birds = app.buttons["Birds"].firstMatch, nests = app.buttons["Flight feathers"].firstMatch
        try #require(birds.waitForExistence(timeout: 5) && nests.waitForExistence(timeout: 5))
        Attachment.record(app.screenshot().pngRepresentation, named: "All tabs, \(appearance).png")
        try app.auditTouchScreen(bar: ["nests.example"])

        // Move immediately across the card, keeping the finger clear of the close button.
        let start = birds.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
        let end = birds.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        let undo = app.buttons["Undo close"].firstMatch
        try #require(undo.waitForExistence(timeout: 5))
        try #require(birds.waitForNonExistence(timeout: 2) && nests.exists)
        undo.tap()
        try #require(birds.waitForExistence(timeout: 5))

        // Hold the very same card first, then drag it onto its neighbor.
        let center = CGVector(dx: 0.5, dy: 0.5)
        birds.coordinate(withNormalizedOffset: center)
            .press(
                forDuration: 1, thenDragTo: nests.coordinate(withNormalizedOffset: center),
                withVelocity: .slow, thenHoldForDuration: 0.4)
        #expect(app.descendants(matching: .any)["Divider"].firstMatch.waitForExistence(timeout: 8))
        #expect(app.waitForTabs(2))
        #expect(app.siteButton("birds.example").waitForExistence(timeout: 8))
    }

    @Test(arguments: Appearance.allCases)
    func shelfPinOpensItsTab(appearance: Appearance) throws {
        #if targetEnvironment(simulator)
            let hinge: XCUIHinge? = if #available(iOS 27.1, *) { XCUIDevice.shared.hinge } else { nil }
            let original = hinge?.angle
            defer { if let original { hinge?.angle = original } }
            hinge?.angle = appearance == .light ? 0 : .pi
        #endif
        let app = try XCUIApplication.touchPlume(["birds.example"], appearance: appearance)
        try app.openMore(over: "birds.example")
        app.buttons["Pin"].firstMatch.tap()
        try #require(app.buttons["Pinned"].firstMatch.waitForExistence(timeout: 5))
        let address = app.siteButton("birds.example")
        try #require(address.waitForExistence(timeout: 8))
        try app.choose("New tab", from: address)
        try #require(app.waitForTabs(2))
        if app.textFields["Search or enter address"].firstMatch.waitForExistence(timeout: 3) {
            app.buttons["Close"].firstMatch.tap()
        }
        let pin = app.buttons["Flight feathers"].firstMatch
        try #require(pin.waitForExistence(timeout: 5))
        #expect(pin.value as? String == "birds.example, Open")
        #expect(pin.frame.width >= 44 && pin.frame.height >= 44)
        pin.tap()
        #expect(address.waitForExistence(timeout: 8))
        #expect(app.waitForTabs(1))
        Attachment.record(app.screenshot().pngRepresentation, named: "Opened pin, \(appearance).png")
        try app.auditTouchScreen(bar: ["birds.example"])
        #if targetEnvironment(simulator)
            if let hinge {
                let width = app.windowSize.width
                hinge.angle = appearance == .light ? .pi : 0
                try #require(address.waitForExistence(timeout: 8))
                #expect(app.waitForTabs(1))
                #expect(app.windowSize.width != width)
            }
        #endif
    }

    @Test func `More opens every screen and pins the site`() async throws {
        let app = try XCUIApplication.touchPlume(["birds.example"])
        for title in ["Downloads", "History", "Bookmarks", "Spaces", "Settings"] {
            try app.openMore(over: "birds.example")
            // Behind the menu, the bar has a Spaces button of its own.
            let choices = app.buttons.matching(NSPredicate(format: "label == %@", title)).allElementsBoundByIndex
            let choice = choices.first { $0.isHittable }
            try #require(choice).tap()
            #expect(app.navigationBars[title].firstMatch.waitForExistence(timeout: 5), "\(title) did not open")
            let done = app.buttons["Done"].firstMatch
            try #require(done.waitForExistence(timeout: 5))
            done.tap()
            try #require(done.waitForNonExistence(timeout: 5))
            try #require(app.siteButton("birds.example").waitForExistence(timeout: 5))
        }
        try app.openMore(over: "birds.example")
        // Private browsing must not offer this one, so it has to be here.
        #expect(app.buttons["Print"].firstMatch.exists)
        try app.auditTouchScreen(bar: ["birds.example"])
        app.buttons["Pin"].firstMatch.tap()
        #expect(app.buttons["Pinned"].firstMatch.waitForExistence(timeout: 5))
        #expect(app.siteButton("birds.example").waitForExistence(timeout: 8))
        try app.openMore(over: "birds.example")
        #expect(app.buttons["Unpin"].firstMatch.exists)
        app.buttons["Text size"].firstMatch.tap()
        #expect(app.buttons["Zoom In"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Zoom In"].firstMatch.tap()
        #expect(app.buttons["110%"].firstMatch.waitForExistence(timeout: 5))
    }
}
