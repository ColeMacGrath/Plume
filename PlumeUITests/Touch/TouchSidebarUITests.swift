import CoreGraphics
import Foundation
import Testing
import XCUIAutomation

/// The Mac’s sidebar and Start Page on an iPad, with a finger, a trackpad and a keyboard.
@MainActor @Suite(.serialized, .endsPlume) struct TouchSidebarUITests {
    /// Opens Plume in the Mac style.
    ///
    /// - Parameters:
    ///   - sites: The addresses to open, in this order.
    ///   - pins: How many pinned sites wait on the shelf.
    ///   - appearance: Light or dark.
    ///   - options: Extra offline fixtures.
    /// - Returns: The running app, with its sidebar on screen.
    /// - Throws: A cancellation on a device without room for a sidebar.
    private func open(
        _ sites: [String] = [], pins: Int = 0, appearance: Appearance = .light, options: [String] = []
    ) throws -> XCUIApplication {
        let app = XCUIApplication.startTouch(
            sites, appearance: appearance, options: ["-uitest-layout", "mac", "-uitest-pins", String(pins)] + options)
        let hide = app.buttons["Hide sidebar"].firstMatch
        guard hide.waitForExistence(timeout: 15) else {
            try #require(app.tabsButton.exists)
            try Test.cancel("Only a wide iPad window has the Mac’s sidebar")
        }
        return app
    }

    /// Waits until the sidebar names a space.
    private func shows(_ space: String, _ app: XCUIApplication) -> Bool {
        app.buttons.matching(NSPredicate(format: "identifier == 'spaceMenu' AND value == %@", space)).firstMatch
            .waitForExistence(timeout: 6)
    }

    /// A local document uses the same card beside the sidebar as a website.
    @Test func filePermissionCard() throws {
        let app = try open(options: ["-uitest-local-html"])
        let run = app.webViews.firstMatch.buttons["Run example"]
        try #require(run.waitForExistence(timeout: 10))
        app.buttons["Site settings"].firstMatch.tap()
        let review = app.buttons["File permissions"].firstMatch
        try #require(review.wait(for: \.isHittable, toEqual: true, timeout: 5))
        review.tap()
        let cancel = app.buttons["Cancel"].firstMatch
        try #require(cancel.wait(for: \.isHittable, toEqual: true, timeout: 5))
        #expect(app.sheets.count == 0)
        #expect(app.windows.firstMatch.frame.contains(cancel.frame))
        #expect(app.switches["Allow JavaScript"].firstMatch.value as? String == "0")
        Attachment.record(app.screenshot().pngRepresentation, named: "File permissions beside the sidebar.png")
        cancel.tap()
        #expect(run.waitForExistence(timeout: 5))
    }

    /// Letters typed while the field was still opening once got lost.
    @Test func `Typing on the start page searches with every letter`() throws {
        let app = try open(pins: 3)
        try #require(app.buttons["shelf-1"].firstMatch.waitForExistence(timeout: 8))
        for letter in "nestlings" { app.typeKey(String(letter), modifierFlags: []) }
        let field = app.textFields.matching(NSPredicate(format: "value CONTAINS %@", "nestlings")).firstMatch
        #expect(field.waitForExistence(timeout: 5))
        Attachment.record(app.screenshot().pngRepresentation, named: "Typed ahead.png")
    }

    /// Return opens it too, but Xcode’s own Return never arrives as a key press on iPad.
    @Test func `Arrow keys walk along the dock and Space opens a site`() throws {
        let app = try open(pins: 6)
        try #require(app.buttons["shelf-1"].firstMatch.waitForExistence(timeout: 8))
        for _ in 0..<3 { app.typeKey(.rightArrow, modifierFlags: []) }
        Attachment.record(app.screenshot().pngRepresentation, named: "Dock, third site.png")
        app.typeKey(.space, modifierFlags: [])
        let title = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "pin2.example")).firstMatch
        #expect(title.waitForExistence(timeout: 8))
    }

    @Test func `The pointer shows a glance at a tab and its close button`() throws {
        let app = try open(["birds.example", "nests.example"])
        let birds = app.sidebarRow("Birds")
        try #require(birds.waitForExistence(timeout: 8))
        birds.hover()
        let close = app.buttons["hover-close"].firstMatch
        try #require(close.waitForExistence(timeout: 5))
        Attachment.record(app.screenshot().pngRepresentation, named: "Tab under the pointer.png")
        close.tap()
        #expect(birds.waitForNonExistence(timeout: 5))
        #expect(app.sidebarRow("Nests").exists || app.sidebarRow("Flight feathers").exists)
    }

    @Test func `A sideways scroll over the sidebar changes the space`() throws {
        let app = try open(["birds.example"])
        app.buttons["spaceMenu"].firstMatch.tap()
        let manage = app.buttons["manageSpaces"].firstMatch
        try #require(manage.wait(for: \.isHittable, toEqual: true, timeout: 5))
        manage.tap()
        // The list still slides in when its first button already exists.
        let add = app.buttons["Add space"].firstMatch
        #expect(add.wait(for: \.isHittable, toEqual: true, timeout: 5))
        add.tap()
        let name = app.textFields["Space name"].firstMatch
        try #require(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Work")
        app.buttons["Save"].firstMatch.tap()
        let work = app.buttons.matching(NSPredicate(format: "identifier == 'openSpace' AND label == 'Work'")).firstMatch
        try #require(work.waitForExistence(timeout: 8))
        work.tap()
        try #require(shows("Work", app))
        let middle = app.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: 130, dy: app.windowSize.height * 0.6))
        middle.scroll(byDeltaX: 160, deltaY: 0)
        #expect(shows("Personal", app))
        middle.scroll(byDeltaX: -160, deltaY: 0)
        #expect(shows("Work", app))
    }

    @Test func `A tab held and dropped below another one changes its place`() throws {
        let app = try open(["birds.example", "nests.example", "eggs.example"])
        let birds = app.sidebarRow("Birds")
        try #require(birds.waitForExistence(timeout: 8))
        let before = birds.identifier, last = app.buttons["tab-3"].firstMatch, first = app.buttons["tab-1"].firstMatch
        try #require(last.exists && first.exists)
        let target = before == "tab-1" ? last : first
        let edge = target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: before == "tab-1" ? 0.92 : 0.08))
        birds.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
            .press(forDuration: 1, thenDragTo: edge, withVelocity: .slow, thenHoldForDuration: 0.4)
        // The row settles after the finger leaves.
        let place = before == "tab-1" ? "tab-3" : "tab-1"
        let moved = NSPredicate(format: "identifier == %@ AND label CONTAINS %@", place, "Birds")
        #expect(app.buttons.matching(moved).firstMatch.waitForExistence(timeout: 5))
        Attachment.record(app.screenshot().pngRepresentation, named: "Tab in its new place.png")
    }

    @Test(arguments: Appearance.allCases) func `The sidebar passes an accessibility audit`(
        appearance: Appearance
    ) throws {
        let app = try open(["birds.example", "nests.example"], appearance: appearance)
        try app.auditTouchScreen(bar: ["nests.example", "Flight feathers", "New tab"])
        Attachment.record(app.screenshot().pngRepresentation, named: "Sidebar, \(appearance).png")
    }

    /// The gray first letters of closed sites are pictures too small to measure, so everything but contrast counts.
    @Test func `Pinned sites in the sidebar pass an accessibility audit`() throws {
        let app = try open(["birds.example"], pins: 5)
        var types = XCUIAccessibilityAuditType.all
        types.remove(.contrast)
        try app.auditTouchScreen(bar: ["birds.example", "Birds", "Flight feathers", "New tab"], for: types)
    }
}
