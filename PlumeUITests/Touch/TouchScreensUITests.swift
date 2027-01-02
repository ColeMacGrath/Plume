import CoreGraphics
import Foundation
import Testing
import Vision
import XCUIAutomation

/// The full screens, private browsing, and the style of the Mac on iPad.
@MainActor @Suite(.serialized, .endsPlume) struct TouchScreensUITests {
    nonisolated private static let screens = ["downloads", "history", "bookmarks", "archive", "spaces", "settings"]
    /// The largest size a person can choose in the system’s settings.
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    #if targetEnvironment(simulator)
        /// Looks at the Home Screen, so it is only there for a simulator, never for a person’s own device.
        @Test func homeScreenActions() async throws {
            let app = try XCUIApplication.touchPlume()
            app.terminate()
            let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            func visibleIcon() async throws -> XCUICoordinate? {
                // After unfolding, SpringBoard can still report coordinates from the cover display.
                // Look for the visible label in this disposable simulator, without saving the image.
                let window = home.windows.firstMatch
                let image = window.screenshot().pngRepresentation
                let words = try await RecognizeTextRequest().perform(on: image)
                guard let label = words.first(where: { $0.topCandidates(1).first?.string == "Plume Debug" }) else {
                    return nil
                }
                let box = label.boundingBox.cgRect
                let point = CGVector(dx: box.midX, dy: 1 - box.maxY)
                return window.coordinate(withNormalizedOffset: point).withOffset(CGVector(dx: 0, dy: -28))
            }
            func choose(_ name: String) async throws {
                XCUIDevice.shared.press(.home)
                // Wait for iPad to finish shrinking the window. On Duo the button can leave the app in front.
                if app.state == .runningForeground, !app.wait(for: .runningBackground, timeout: 3),
                    app.state == .runningForeground
                {
                    let window = app.windows.firstMatch
                    let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.997))
                    let middle = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    edge.press(forDuration: 0.05, thenDragTo: middle, withVelocity: 2200, thenHoldForDuration: 0)
                }
                try #require(home.wait(for: .runningForeground, timeout: 5))
                // SpringBoard can report foreground during the transition from the app switcher.
                // Wait for an icon before measuring the label on the active display.
                try #require(home.icons.firstMatch.waitForExistence(timeout: 5))
                var target = try await visibleIcon()
                // Termination can leave the simulator in the App Library or on the first of two pages.
                if target == nil {
                    home.swipeRight()
                    target = try await visibleIcon()
                }
                for _ in 0..<2 where target == nil {
                    home.swipeLeft()
                    target = try await visibleIcon()
                }
                let icon = try #require(target)
                icon.press(forDuration: 0.8)
                let item = home.descendants(matching: .any)[name].firstMatch
                try #require(item.waitForExistence(timeout: 5))
                item.tap()
            }
            /// Reads the screen itself. After the app was suspended, XCTest can keep the elements from before.
            func shows(_ wanted: [String], not gone: [String] = []) async throws -> Bool {
                let limit = ContinuousClock.now + .seconds(20)
                while .now < limit {
                    try await Task.sleep(for: .milliseconds(500))
                    let picture = XCUIScreen.main.screenshot().pngRepresentation
                    let words = try await RecognizeTextRequest().perform(on: picture)
                        .compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                    if wanted.allSatisfy(words.contains), !gone.contains(where: words.contains) { return true }
                }
                return false
            }
            let privacy = "Plume forgets these pages"
            try await choose("New Private Tab")
            #expect(try await shows([privacy]))
            // The next choice replaces the screen of the one before, and leaves private browsing.
            try await choose("Show Bookmarks")
            #expect(try await shows(["Bookmarks", "Archive", "No entries here"], not: [privacy]))
            try await choose("Show Downloads")
            #expect(try await shows(["No downloads yet"], not: ["No entries here"]))
            try await choose("New Tab")
            #expect(try await shows(["Personal", "Search"], not: ["No downloads yet", privacy]))
        }
    #endif

    @Test func hardenedBrowsing() async throws {
        let app = XCUIApplication.startTouch(options: ["-uitest-sheet", "settings"])
        try #require(app.buttons["Done"].firstMatch.waitForExistence(timeout: 10))
        let all = app.switches["hardenAll"].firstMatch
        let space = app.switches["hardenSpace"].firstMatch
        let privateTabs = app.switches["hardenPrivate"].firstMatch
        for _ in 0..<5 where !privateTabs.isHittable { app.swipeUp() }
        try #require(privateTabs.waitForExistence(timeout: 5))
        // Bring the entire section above the bottom edge, including its explanation.
        let height = app.windowSize.height
        if privateTabs.frame.maxY > height - 100 {
            let x = app.windowSize.width / 2
            app.drag(from: CGPoint(x: x, y: height * 0.6), to: CGPoint(x: x, y: height * 0.3), velocity: .slow)
        }
        #expect(all.value as? String == "0" && space.value as? String == "0")
        #expect(privateTabs.value as? String == "1")
        Attachment.record(app.screenshot().pngRepresentation, named: "Hardened browsing.png")
        all.switches.firstMatch.tap()
        #expect(all.value as? String == "1" && space.value as? String == "1")
        #expect(!space.isEnabled && !privateTabs.isEnabled)
        all.switches.firstMatch.tap()
        #expect(all.value as? String == "0" && space.value as? String == "0")
        #expect(space.isEnabled && privateTabs.isEnabled)
        var unsure: Set<TextSample> = []
        try app.auditTouchScreen { unsure.insert($0) }
        // The system's inline navigation title has a fixed size. Verify the whole title in the picture.
        if unsure.contains(where: { $0.label == "Settings" }),
            app.navigationBars.staticTexts["Settings"].firstMatch.exists
        {
            #expect(app.navigationBars.staticTexts["Settings"].firstMatch.showsWholeLabel)
            unsure = unsure.filter { $0.label != "Settings" }
        }
        try await checkGrowth(unsure, screen: "settings")
    }

    @Test(arguments: screens, Appearance.allCases)
    func `Every screen passes the accessibility audit`(screen: String, appearance: Appearance) async throws {
        let app = try await open(screen, appearance: appearance, options: [])
        // Without this, a test for dark could look at a light screen and still count as both.
        try #require(appearance.matches(app.screenshot(), sampleLeadingPadding: true), "Not \(appearance)")
        Attachment.record(app.screenshot().pngRepresentation, named: "\(screen), \(appearance).png")
        var unsure: Set<TextSample> = []
        try app.auditTouchScreen { unsure.insert($0) }
        app.measureAllText()
        // The rest of a long list.
        for _ in 0..<2 where screen == "settings" {
            app.swipeUp()
            try app.auditTouchScreen { unsure.insert($0) }
            app.measureAllText()
        }
        app.buttons["Done"].firstMatch.tap()
        #expect(app.tabsButton.waitForExistence(timeout: 5))
        // Colors don’t change the size of text, so one appearance answers for both.
        if appearance == .light { try await checkGrowth(unsure, screen: screen) }
    }

    /// The check itself, with words as a picture gives them.
    @Test func `A shortened label never counts as whole`() {
        #expect(TextSample.reads("Each space has sepa-\nrate tabs", all: "Each space has separate tabs"))
        #expect(TextSample.reads("Politica de privacidad", all: "Política de privacidad"))
        // It grew by a line and still lost its end.
        #expect(!TextSample.reads("Each space has separate…", all: "Each space has separate tabs"))
        // One word on screen can’t stand in for two.
        #expect(!TextSample.reads("Never ask again", all: "Never, never ask again"))
        #expect(!TextSample.reads("again Never ask", all: "Never ask again"))
        #expect(!TextSample.reads("Use :g, :d or ib", all: "Use :g, :d or :b"))
        #expect(!TextSample.reads("", all: "…"))
    }

    /// Checks the words in each screenshot against the accessibility label.
    ///
    /// The older synchronous recognizer mistook the shortcut “:b” for “ib”.
    private func readable(_ elements: [XCUIElement], endOnly: Bool = false) async throws -> Bool {
        for element in elements {
            let label = element.label
            let expected = endOnly ? label.split(separator: " ").suffix(4).joined(separator: " ") : label
            let words = try await RecognizeTextRequest().perform(on: element.screenshot().pngRepresentation)
                .compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
            guard TextSample.reads(words, all: expected) else { return false }
        }
        return true
    }

    /// Looks for the same text at the largest size, on the screen itself and not in the bar behind it.
    ///
    /// Text that seemed cut off has to show all its words there. Text that seemed to keep its size has to grow.
    private func checkGrowth(_ samples: Set<TextSample>, screen: String) async throws {
        guard !samples.isEmpty else { return }
        var unsure = samples
        let large = try await open(screen, options: Self.largest)
        // On iPad the screen is a sheet in the middle of the window, so only its own list counts.
        let view = large.windows.firstMatch.frame
        let list = large.collectionViews.allElementsBoundByIndex.first(where: \.isHittable)?.frame ?? view
        let area = list.intersection(view)
        for step in 0..<40 where !unsure.isEmpty {
            // Less than half a screen without a push, so no text passes by between two looks.
            if step > 0 {
                let x = area.minX + area.width * 0.4
                large.drag(
                    from: CGPoint(x: x, y: area.minY + area.height * 0.75),
                    to: CGPoint(x: x, y: area.minY + area.height * 0.35), velocity: .slow)
            }
            for sample in unsure {
                // The system's title keeps its size by design, so it only has to show all its words.
                let title = large.navigationBars.staticTexts.named(sample.label)
                if sample.type == .staticText, title.exists {
                    if try await readable([title]) { unsure.remove(sample) }
                    continue
                }
                let same = NSPredicate(format: "label == %@", sample.label)
                // A row that speaks as one takes the touches of its text, so what is inside the list counts too.
                let rows = large.collectionViews.descendants(matching: sample.type).matching(same)
                    .allElementsBoundByIndex.filter { !$0.frame.isEmpty }
                let seen =
                    rows.isEmpty
                    ? large.descendants(matching: sample.type).matching(same).allElementsBoundByIndex
                        .filter(\.isHittable) : rows
                if sample.isCutOff {
                    // Only an element that is wholly in sight can show all of it. A paragraph taller than a small
                    // screen shows its last words, which are the ones that get cut off.
                    let whole = seen.filter { view.contains($0.frame) && !large.isCut($0.frame) }
                    let ends = seen.filter {
                        $0.frame.height > area.height * 0.5 && $0.frame.maxY > area.midY
                            && $0.frame.maxY < area.maxY - 40
                    }
                    guard !whole.isEmpty || !ends.isEmpty else { continue }
                    if try await readable(whole), try await readable(ends, endOnly: true) {
                        unsure.remove(sample)
                    }
                } else if !seen.isEmpty, seen.allSatisfy({ $0.frame.height > sample.height * 1.3 }) {
                    // Every occurrence must grow, even when two rows have the same words.
                    unsure.remove(sample)
                }
            }
        }
        let cut = unsure.filter(\.isCutOff).map(\.label).sorted(), fixed = unsure.filter { !$0.isCutOff }
        #expect(cut.isEmpty, "These don’t show all their words at the largest size: \(cut)")
        #expect(fixed.isEmpty, "These don’t grow with the text size: \(fixed.map(\.label).sorted())")
    }

    @Test(arguments: screens) func `Every screen can still be read and closed with the largest text`(
        screen: String
    ) async throws {
        let app = try await open(screen, options: Self.largest)
        let done = app.buttons["Done"].firstMatch
        #expect(done.isHittable)
        #expect(app.windows.firstMatch.frame.contains(done.frame))
        // A row below the edge of a sheet looks cut off, so the list is scrolled to it afterwards.
        var unsure: Set<TextSample> = []
        try app.auditTouchScreen(
            for: [.contrast, .hitRegion, .sufficientElementDescription, .trait, .textClipped]
        ) { unsure.insert($0) }
        // The end of a long list counts as well. The list stops there by itself.
        if screen == "settings" {
            for _ in 0..<12 { app.swipeUp(velocity: .fast) }
            Attachment.record(app.screenshot().pngRepresentation, named: "Before the audit, end of \(screen).png")
            // The audit changes the text size, and the end of the list leaves the screen meanwhile. Its doubts about cut
            // off words are checked afterwards on the screen as a person sees it.
            try app.auditTouchScreen(
                for: [.hitRegion, .sufficientElementDescription, .trait, .textClipped]
            ) { unsure.insert($0) }
        }
        done.tap()
        #expect(done.waitForNonExistence(timeout: 5))
        try await checkGrowth(unsure, screen: screen)
    }

    /// Every address shows Plume’s own article here, so the test never contacts the website.
    @Test(
        arguments: [("en", ["Privacy Policy", "Support"]), ("es", ["Política de privacidad", "Ayuda"])],
        ["privacy", "support"])
    func `Settings opens the policy and support in a tab`(words: (String, [String]), page: String) async throws {
        let (language, titles) = words
        let app = XCUIApplication.startTouch(
            ["birds.example"], options: ["-uitest-sheet", "settings", "-AppleLanguages", "(\(language))"])
        let policy = app.links["website-privacy"].firstMatch, help = app.links["website-support"].firstMatch
        for _ in 0..<8 where !help.isHittable { app.swipeUp() }
        try #require(policy.isHittable && help.isHittable)
        #expect([policy.label, help.label] == titles)
        #expect(min(policy.frame.height, help.frame.height) >= 44)
        Attachment.record(app.screenshot().pngRepresentation, named: "Settings links \(language).png")
        (page == "privacy" ? policy : help).tap()
        let site = app.siteButton("colemacgrath.github.io")
        try #require(site.waitForExistence(timeout: 10))
        #expect(!policy.exists)
        Attachment.record(app.screenshot().pngRepresentation, named: "\(page) tab \(language).png")
        // Both links lead to the same site, so only the whole address tells them apart.
        site.tap()
        let field = app.textFields.firstMatch
        try #require(field.waitForExistence(timeout: 5))
        let path = "colemacgrath.github.io/Plume/" + (language == "es" ? "es/" : "") + page
        #expect((field.value as? String)?.contains(path) == true, "\(field.value ?? "nothing")")
    }

    /// Starts Plume with one screen open.
    private func open(
        _ screen: String, appearance: Appearance = .light, options: [String]
    ) async throws -> XCUIApplication {
        // The bar lies behind the screen, so only the screen’s own button counts here.
        let app = XCUIApplication.startTouch(appearance: appearance, options: ["-uitest-sheet", screen] + options)
        try #require(app.buttons["Done"].firstMatch.waitForExistence(timeout: 15))
        return app
    }

    @Test func `Private browsing ends with its last tab and never comes back`() async throws {
        let app = try XCUIApplication.touchPlume(["birds.example"])
        try app.choose("Private", from: app.buttons["Spaces"].firstMatch)
        let spaces = app.buttons.matching(NSPredicate(format: "label == 'Spaces' AND value == 'Private'")).firstMatch
        try #require(spaces.waitForExistence(timeout: 8))
        app.siteButton("Search").tap()
        let field = app.textFields["Search or enter address"].firstMatch
        try #require(field.waitForExistence(timeout: 5))
        field.typeText("nests.example\n")
        try #require(app.siteButton("nests.example").waitForExistence(timeout: 8))
        // Nothing here may keep the page.
        try app.openMore(over: "nests.example")
        #expect(app.buttons["Close private tabs"].firstMatch.exists)
        for title in ["Pin", "Add bookmark", "History", "Bookmarks", "Print"] {
            #expect(!app.buttons[title].firstMatch.exists, "Private browsing offers \(title)")
        }
        app.buttons["Close private tabs"].firstMatch.tap()
        #expect(spaces.waitForNonExistence(timeout: 8))
        #expect(app.siteButton("birds.example").waitForExistence(timeout: 8))
        // A new private session starts empty.
        try app.choose("Private", from: app.buttons["Spaces"].firstMatch)
        try #require(spaces.waitForExistence(timeout: 8))
        #expect(app.siteButton("Search").waitForExistence(timeout: 5))
        #expect(app.tabCount == 1)
    }

    @Test func `The Mac’s style needs a window with room for a sidebar`() async throws {
        let app = try XCUIApplication.touchPlume(["birds.example", "nests.example"])
        try app.openMore(over: "nests.example")
        let layout = app.buttons["Layout"].firstMatch, mac = app.buttons["Mac"].firstMatch
        guard layout.exists else {
            #expect(app.windowSize.width < 744 && !mac.exists)
            return
        }
        layout.tap()
        // An iPhone Duo offers the side of its address instead, however wide it is.
        if app.staticTexts["Address when open"].firstMatch.waitForExistence(timeout: 3) {
            #expect(!mac.exists)
            return
        }
        try #require(mac.waitForExistence(timeout: 5))
        mac.tap()
        let hide = app.buttons["Hide sidebar"].firstMatch
        try #require(hide.waitForExistence(timeout: 8))
        #expect(!app.tabsButton.exists)
        // The address and the title above it stay on one line.
        try app.auditTouchScreen(bar: ["nests.example", "Flight feathers", "New tab"])
        // Holding a tab offers to close them all, with the same question as everywhere.
        let row = app.sidebarRow("Birds")
        try #require(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1)
        let all = app.buttons["Close all tabs"].firstMatch
        try #require(all.waitForExistence(timeout: 5))
        all.tap()
        let question = app.alerts["Close all tabs?"]
        try #require(question.waitForExistence(timeout: 5))
        question.buttons["Cancel"].tap()
        hide.tap()
        let show = app.buttons["Show sidebar"].firstMatch
        #expect(show.waitForExistence(timeout: 5))
        show.tap()
        #expect(hide.waitForExistence(timeout: 5))
        // New tabs appear first. Select the older page, close it and keep this window.
        app.typeKey("2", modifierFlags: .command)
        let birds = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "birds.example")).firstMatch
        try #require(birds.waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        let nests = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "nests.example")).firstMatch
        try #require(nests.waitForExistence(timeout: 5))
        #expect(hide.exists && !birds.exists)
        app.webViews.firstMatch.tap()
        app.typeKey("f", modifierFlags: .command)
        #expect(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        app.terminate()
        try await checkShortcutSettings()
    }

    /// Eighty pins once pushed the tabs and the buttons below out of the window.
    @Test func `Many pins in the sidebar leave the tabs and the buttons in reach`() async throws {
        let app = try XCUIApplication.touchPlume(
            ["birds.example", "nests.example"], options: ["-uitest-pins", "80"])
        try app.openMore(over: "nests.example")
        let layout = app.buttons["Layout"].firstMatch, mac = app.buttons["Mac"].firstMatch
        guard app.windowSize.width >= 744, layout.exists else { return }
        layout.tap()
        if app.staticTexts["Address when open"].firstMatch.waitForExistence(timeout: 3) { return }
        try #require(mac.waitForExistence(timeout: 5))
        mac.tap()
        let settings = app.buttons["Settings"].firstMatch
        try #require(settings.waitForExistence(timeout: 8))
        #expect(settings.isHittable && app.windows.firstMatch.frame.contains(settings.frame))
        #expect(app.sidebarRow("Birds").isHittable)
        let first = app.sidebarRow("Pin0"), last = app.sidebarRow("Pin79")
        try #require(first.waitForExistence(timeout: 5))
        Attachment.record(app.screenshot().pngRepresentation, named: "Many pins.png")
        // The first pin leaves the screen, so every drag starts at the same place of the shelf.
        let shelf = app.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: 130, dy: app.windowSize.height * 0.35))
        for _ in 0..<12 where !last.exists || !last.isHittable {
            shelf.press(forDuration: 0.02, thenDragTo: shelf.withOffset(CGVector(dx: 0, dy: -160)))
        }
        #expect(last.exists && last.isHittable)
        #expect(settings.isHittable && app.sidebarRow("Birds").isHittable)
        Attachment.record(app.screenshot().pngRepresentation, named: "Many pins, last one.png")
    }

    /// Sites past the last line once had no way onto the screen.
    @Test func `More pins than fit stand on pages that a push or the dots turn`() async throws {
        let app = try XCUIApplication.touchPlume(options: ["-uitest-pins", "200"])
        let dots = app.descendants(matching: .any)["shelfPages"].firstMatch
        try #require(dots.waitForExistence(timeout: 10))
        let first = app.buttons["Pin0"].firstMatch
        try #require(first.isHittable)
        #expect((dots.value as? String)?.hasPrefix("1 ") == true && !app.buttons["Pin199"].exists)
        #expect(dots.frame.height >= 44 && app.windows.firstMatch.frame.contains(dots.frame))
        Attachment.record(app.screenshot().pngRepresentation, named: "Pins, first page.png")
        let row = first.frame.midY, width = app.windowSize.width
        app.drag(
            from: CGPoint(x: width * 0.75, y: row), to: CGPoint(x: width * 0.2, y: row), hold: 0, velocity: .fast,
            stay: 0)
        try #require(first.waitForNonExistence(timeout: 5))
        #expect((dots.value as? String)?.hasPrefix("2 ") == true)
        Attachment.record(app.screenshot().pngRepresentation, named: "Pins, second page.png")
        // The leading half of the dots goes back, the other one on.
        dots.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        #expect(first.waitForExistence(timeout: 5))
        let last = app.buttons["Pin199"].firstMatch
        // A low window shows one line of eight, which makes 25 pages.
        for _ in 0..<30 where !last.exists {
            dots.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
            _ = last.waitForExistence(timeout: 1)
        }
        try #require(last.isHittable)
        Attachment.record(app.screenshot().pngRepresentation, named: "Pins, last page.png")
        try app.auditTouchScreen(for: [.hitRegion, .sufficientElementDescription, .trait])
        last.tap()
        #expect(app.siteButton("pin199.example").waitForExistence(timeout: 10))
    }

    @Test func libraryQuestions() throws {
        let app = XCUIApplication.startTouch(options: ["-uitest-sheet", "history"])
        let clear = app.buttons["Clear history"].firstMatch
        try #require(clear.waitForExistence(timeout: 15))
        clear.tap()
        app.buttons["All time"].firstMatch.tap()
        let cancel = app.buttons["Cancel"].firstMatch
        try #require(cancel.wait(for: \.isHittable, toEqual: true, timeout: 5))
        #expect(app.staticTexts["Delete history?"].firstMatch.exists)
        #expect(app.buttons["Delete"].firstMatch.isHittable)
        Attachment.record(app.screenshot().pngRepresentation, named: "History confirmation.png")
        cancel.tap()
        try #require(cancel.waitForNonExistence(timeout: 5))
        app.segmentedControls.buttons["Bookmarks"].firstMatch.tap()
        let add = app.buttons["Add bookmark"].firstMatch
        try #require(add.waitForExistence(timeout: 5))
        add.tap()
        let address = app.textFields["bookmarkAddress"].firstMatch
        try #require(address.waitForExistence(timeout: 5))
        #expect(app.buttons["Save"].firstMatch.isHittable)
        Attachment.record(app.screenshot().pngRepresentation, named: "New bookmark.png")
        cancel.tap()
        #expect(address.waitForNonExistence(timeout: 5))
    }

    @Test func spaceEmoji() async throws {
        let app = try await open("spaces", options: [])
        let edit = app.buttons["Edit Personal"].firstMatch
        try #require(edit.waitForExistence(timeout: 5))
        edit.tap()
        let icon = app.buttons["spaceIcon"].firstMatch
        try #require(icon.waitForExistence(timeout: 5))
        icon.tap()
        let emoji = app.textFields["spaceEmoji"].firstMatch
        try #require(emoji.waitForExistence(timeout: 5))
        let use = app.buttons["Use emoji"].firstMatch
        #expect(!use.isEnabled)
        Attachment.record(app.screenshot().pngRepresentation, named: "Choose icon.png")
        emoji.tap()
        emoji.typeText("🌿")
        try #require(use.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        try #require(use.wait(for: \.isHittable, toEqual: true, timeout: 5))
        Attachment.record(app.screenshot().pngRepresentation, named: "Enter emoji.png")
        use.tap()
        let dismissed = emoji.waitForNonExistence(timeout: 5)
        if !dismissed { Attachment.record(app.screenshot().pngRepresentation, named: "Emoji failure.png") }
        try #require(dismissed)
        #expect(icon.value as? String == "🌿")
        app.buttons["Save"].firstMatch.tap()
        try #require(edit.waitForExistence(timeout: 5))
        edit.tap()
        try #require(icon.waitForExistence(timeout: 5))
        #expect(icon.value as? String == "🌿")
        icon.tap()
        app.buttons["Automatic"].firstMatch.tap()
        #expect(icon.value as? String == "Automatic")
    }

    @Test func `A tap opens a space and the pencil edits it`() async throws {
        let app = try await open("spaces", options: [])
        app.buttons["Add space"].firstMatch.tap()
        let name = app.textFields["Space name"].firstMatch
        try #require(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Work")
        app.buttons["Save"].firstMatch.tap()
        let work = app.buttons.matching(NSPredicate(format: "identifier == 'openSpace' AND label == 'Work'")).firstMatch
        try #require(work.waitForExistence(timeout: 8))
        #expect(!work.isSelected && app.buttons["Personal"].firstMatch.isSelected)
        Attachment.record(app.screenshot().pngRepresentation, named: "Spaces list.png")
        app.buttons["Edit Work"].firstMatch.tap()
        try #require(name.waitForExistence(timeout: 5))
        #expect(name.value as? String == "Work")
        app.buttons["Forest"].firstMatch.tap()
        let icon = app.buttons["spaceIcon"].firstMatch
        try #require(icon.waitForExistence(timeout: 5))
        icon.tap()
        let leaf = app.buttons["spaceSymbol.leaf.fill"].firstMatch
        try #require(leaf.waitForExistence(timeout: 5))
        leaf.tap()
        app.buttons["Save"].firstMatch.tap()
        try #require(work.waitForExistence(timeout: 5))
        app.buttons["Edit Work"].firstMatch.tap()
        try #require(icon.waitForExistence(timeout: 5))
        #expect(icon.value as? String == "Leaf")
        #expect(app.buttons["Forest"].firstMatch.isSelected)
        Attachment.record(app.screenshot().pngRepresentation, named: "Custom space.png")
        app.buttons["BackButton"].firstMatch.tap()
        try #require(work.waitForExistence(timeout: 5))
        work.tap()
        let current = NSPredicate(format: "label == 'Spaces' AND value == 'Work'")
        #expect(app.buttons.matching(current).firstMatch.waitForExistence(timeout: 8))
        #expect(!app.navigationBars["Spaces"].exists)
    }

    @Test func `After two early ends nothing loads until the person decides`() async throws {
        for (choice, shows) in [("Start with a new tab", "Search"), ("Review saved tabs", "New tab")] {
            let app = XCUIApplication.startTouch(options: ["-uitest-restore-question"])
            let question = app.alerts["Plume stopped while opening your last page."].firstMatch
            try #require(question.waitForExistence(timeout: 15))
            #expect(!app.webViews.firstMatch.exists)
            Attachment.record(app.screenshot().pngRepresentation, named: "Restore question, \(choice).png")
            try app.performAccessibilityAuditAtAnyScale(for: [.hitRegion, .textClipped, .sufficientElementDescription])
            question.buttons[choice].firstMatch.tap()
            #expect(question.waitForNonExistence(timeout: 5))
            #expect(app.buttons[shows].firstMatch.waitForExistence(timeout: 5), "\(choice)")
            #expect(!app.webViews.firstMatch.exists)
            app.terminate()
        }
    }

    private func checkShortcutSettings() async throws {
        let app = try await open("settings", options: [])
        let close = app.buttons["close"].firstMatch
        // The form creates shortcut rows as they scroll into view.
        // Restore is the last one the test needs, and stands below the others.
        let restore = app.buttons["Restore Standard Shortcuts"].firstMatch
        for _ in 0..<4 where !restore.isHittable { app.swipeUp(velocity: .slow) }
        try #require(close.waitForExistence(timeout: 5))
        #expect(close.label == "Close tab, ⌥⌘K")
        close.tap()
        let alternate = app.buttons["⌃⌘K"].firstMatch
        try #require(alternate.waitForExistence(timeout: 5))
        alternate.tap()
        try #require(close.wait(for: \.label, toEqual: "Close tab, ⌃⌘K", timeout: 5))
        restore.tap()
        #expect(close.wait(for: \.label, toEqual: "Close tab, ⌥⌘K", timeout: 5))
    }
}
