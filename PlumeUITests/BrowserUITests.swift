import AppKit
import Testing
import XCUIAutomation

/// Verifies that a local document reaches the window and closes from the keyboard.
@MainActor struct BrowserUITests {
    @Test(arguments: Appearance.allCases)
    func `A system sheet shares one test file only after confirmation`(appearance: Appearance) throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let stem = "Flight-" + UUID().uuidString.prefix(8)
        let name = stem + ".txt"
        try Data("Herons".utf8).write(to: folder.appending(path: name))
        try Data("Not selected".utf8).write(to: folder.appending(path: "Other.txt"))
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-upload")
        app.launchEnvironment["PLUME_TEST_PICKER"] = folder.path(percentEncoded: false)
        app.launch()
        defer { app.terminate() }
        let page = app.webViews.firstMatch
        let pick = page.buttons["Pick a test file"]
        try #require(pick.waitForExistence(timeout: 10))
        pick.click()
        let recipient = app.staticTexts["Share selected files with upload.example?"]
        try #require(recipient.waitForExistence(timeout: 6))
        app.typeKey(.escape, modifierFlags: [])
        try #require(recipient.waitForNonExistence(timeout: 5))
        try #require(page.staticTexts["Selection cancelled"].waitForExistence(timeout: 5))
        pick.click()
        try #require(recipient.waitForExistence(timeout: 6))
        let file = app.textFields.matching(NSPredicate(format: "value == %@ OR value == %@", name, stem)).firstMatch
        try #require(file.waitForExistence(timeout: 6))
        app.typeText(String(stem))
        try #require(app.buttons["Share"].isEnabled)
        app.typeKey(.return, modifierFlags: [])
        try #require(recipient.waitForNonExistence(timeout: 5))
        try #require(page.staticTexts["One test file received"].waitForExistence(timeout: 8))
        let image = app.windows.firstMatch.screenshot()
        // The receipt text can cross the window center. Check both backgrounds in their margins.
        #expect(appearance.matches(image, sampleLeadingPadding: true))
        #expect(appearance.matches(page.screenshot(), sampleLeadingPadding: true))
        Attachment.record(image.image, named: "File selected, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }

    private final class VideoResource {}

    @Test(arguments: Appearance.allCases)
    func `A website needs interaction and keeps a native exit in full screen`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-fullscreen")
        let site = (appearance == .dark ? String(repeating: "wetlands.", count: 20) : "") + "gallery.example:8443"
        if appearance == .dark { app.launchArguments.append("-uitest-long-site") }
        app.launch()
        defer { app.terminate() }
        let enter = app.webViews.buttons["Open gallery"]
        let exit = app.buttons["Exit full screen (Esc)"]
        // The page enables this button only after WebKit rejects its request on load.
        try #require(enter.waitForExistence(timeout: 10))
        #expect(!exit.exists)
        enter.click()
        try #require(app.webViews.buttons["Expanded"].waitForExistence(timeout: 8))
        try #require(exit.waitForExistence(timeout: 6))
        let identity = app.staticTexts["fullScreenSite"]
        try #require(identity.waitForExistence(timeout: 5))
        #expect(identity.value as? String == site || identity.label == site)
        #expect(exit.isHittable)
        let notice = app.groups["fullScreenNotice"]
        try #require(notice.exists)
        #expect(notice.staticTexts["Not secure"].exists)
        let shot = notice.screenshot()
        #expect(appearance.matches(shot, sampleLeadingPadding: true))
        Attachment.record(shot.image, named: "Gallery, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        if appearance == .dark { app.typeKey(.escape, modifierFlags: []) } else { exit.click() }
        try #require(exit.waitForNonExistence(timeout: 6))
        try #require(app.webViews.buttons["Returned to page"].waitForExistence(timeout: 6))
        #expect(!identity.exists)
    }

    private func clipWidth(_ shot: XCUIScreenshot) throws -> Int {
        let image = try #require(NSBitmapImageRep(data: shot.pngRepresentation))
        let y = image.pixelsHigh / 3
        let teal = stride(from: 0, to: image.pixelsWide, by: 16).filter { x in
            guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.greenComponent - color.redComponent > 0.2
                && abs(color.greenComponent - color.blueComponent) < 0.1
        }
        let first = try #require(teal.first)
        let last = try #require(teal.last)
        return last - first
    }

    @Test(arguments: Appearance.allCases)
    func `A local video offers a native way out of full screen`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        let file = try #require(Bundle(for: VideoResource.self).url(forResource: "Teal", withExtension: "mp4"))
        app.launchEnvironment["PLUME_TEST_VIDEO"] = try Data(contentsOf: file).base64EncodedString()
        app.launchArguments.append("-uitest-video")
        app.launch()
        let page = app.webViews.firstMatch
        try #require(page.waitForExistence(timeout: 8))
        try #require(page.buttons["Play"].waitForExistence(timeout: 5))
        page.buttons["Play"].click()
        try #require(page.buttons["Pause"].waitForExistence(timeout: 5))
        let enter = app.buttons["Full-screen video"]
        let window = app.windows.firstMatch
        let original = window.frame
        let field = app.textFields["address"]
        app.typeKey("l", modifierFlags: .command)
        field.typeText("unsent search")
        try #require(field.value as? String == "unsent search")
        let inline = try clipWidth(window.screenshot())
        try #require(inline > 0)
        enter.click()
        let exit = app.buttons["Exit full screen (Esc)"]
        try #require(exit.waitForExistence(timeout: 5))
        #expect(window.frame.height > original.height)
        let full = window.screenshot()
        #expect(try clipWidth(full) > inline)
        Attachment.record(full.image, named: "Video, \(appearance)")
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        if appearance == .dark { app.typeKey(.escape, modifierFlags: []) } else { exit.click() }
        try #require(exit.waitForNonExistence(timeout: 5))
        try #require(enter.waitForExistence(timeout: 5))
        #expect(window.frame.height == original.height)
        #expect(try clipWidth(window.screenshot()) == inline)
        #expect(field.value as? String == "unsent search")
    }

    @Test(arguments: Appearance.allCases)
    func `Recovery explains the safe next action`(appearance: Appearance) throws {
        for (reason, title) in [
            ("offline", "You’re offline."),
            ("unreachable", "This site couldn’t be reached."),
            ("certificate", "The connection isn’t secure."),
            ("terminated", "This page stopped responding."),
        ] {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-page-failure", "-uitest-" + reason]
            if reason == "terminated" { app.launchArguments.append("-uitest-webkit-update") }
            app.launch()
            defer { app.terminate() }
            let heading = app.staticTexts["recoveryHeading"]
            try #require(heading.waitForExistence(timeout: 8))
            #expect(heading.label == title || heading.value as? String == title)
            if reason == "terminated" {
                let update = "WebKit was updated. Quit and reopen Plume when you’re ready."
                #expect(
                    app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@", update, update))
                        .firstMatch.waitForExistence(
                            timeout: 5))
            }
            let picture = app.windows.firstMatch.screenshot()
            Attachment.record(picture.image, named: "Recovery-\(reason), \(appearance)")
            #expect(appearance.matches(picture))
            try app.performAccessibilityAudit { app.isSystemContainer($0) }
            if reason == "certificate" {
                #expect(!app.buttons["Try again"].exists)
                #expect(!app.buttons["Return to previous page"].exists)
            } else {
                try #require(app.buttons["Try again"].exists)
                app.typeKey(.return, modifierFlags: [])
                try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
            }
        }
    }

    @Test(arguments: Appearance.allCases)
    func `Answer a website message and protect a draft on navigation`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-panels")
        app.launch()
        let window = app.windows.firstMatch
        try #require(app.buttons["OK"].waitForExistence(timeout: 10))
        let alert = window.screenshot()
        Attachment.record(alert.image, named: "Website alert, \(appearance)")
        #expect(appearance.matches(alert))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("o", modifierFlags: [.command, .shift])
        try #require(app.buttons["OK"].waitForNonExistence(timeout: 5))
        let field = app.webViews.firstMatch.textViews.firstMatch
        try #require(field.waitForExistence(timeout: 5))
        field.click()
        field.typeText("flying")
        func visit() {
            app.typeKey("l", modifierFlags: .command)
            let address = app.textFields["address"]
            address.typeText("next.example")
            address.typeKey(.return, modifierFlags: [])
        }
        visit()
        let stay = app.buttons["Stay"]
        try #require(stay.waitForExistence(timeout: 5))
        let leave = window.screenshot()
        Attachment.record(leave.image, named: "Leave form, \(appearance)")
        #expect(appearance.matches(leave))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey(.escape, modifierFlags: [])
        try #require(stay.waitForNonExistence(timeout: 5))
        #expect((field.value as? String)?.contains("flying") == true)
        visit()
        try #require(stay.waitForExistence(timeout: 5))
        app.typeKey("l", modifierFlags: [.command, .shift])
        #expect(app.webViews.firstMatch.staticTexts["Next offline page"].waitForExistence(timeout: 8))
    }

    @Test(arguments: Appearance.allCases)
    func `A failed page stops announcing that it is opening`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-page-failure")
        app.launch()
        let message = "This page couldn’t open."
        let failure = app.staticTexts["recoveryHeading"]
        try #require(failure.waitForExistence(timeout: 5))
        #expect(failure.label == message || failure.value as? String == message)
        let opening = app.staticTexts.matching(NSPredicate(format: "value == %@", "Opening page…"))
        #expect(!opening.firstMatch.exists)
        let retry = app.buttons["Try again"]
        try #require(retry.waitForExistence(timeout: 5))
        let picture = app.windows.firstMatch.screenshot()
        Attachment.record(picture.image, named: "Failure, \(appearance)")
        #expect(appearance.matches(picture))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        retry.click()
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        #expect(!failure.exists)
        #expect(!retry.exists)
        #expect(app.windows.count == 1)
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
    }

    @Test(arguments: Appearance.allCases)
    func `A saved page is readable and closes with the window`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        let window = app.windows.firstMatch
        let page = window.webViews.firstMatch
        try #require(page.waitForExistence(timeout: 8))
        try #require(page.staticTexts["Flight feathers"].waitForExistence(timeout: 5))
        let picture = window.screenshot()
        Attachment.record(picture.image, named: "Page, \(appearance)")
        #expect(appearance.matches(picture))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey("w", modifierFlags: .command)
        #expect(window.waitForNonExistence(timeout: 5))
    }

    @Test(arguments: Appearance.allCases)
    func `Keyboard navigation opens saved pages and traverses history`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-navigation")
        app.launch()
        func shows(_ text: String) -> Bool {
            app.staticTexts.matching(NSPredicate(format: "value == %@", text)).firstMatch.waitForExistence(timeout: 5)
        }
        let field = app.textFields["address"]
        try #require(field.waitForExistence(timeout: 5))
        for name in ["one.example", "two.example"] {
            app.typeKey("l", modifierFlags: .command)
            if name == "two.example" {
                try #require(field.value as? String == "https://one.example")
            }
            field.typeText(name)
            field.typeKey(.return, modifierFlags: [])
            try #require(shows(name))
        }
        let picture = app.windows.firstMatch.screenshot()
        Attachment.record(picture.image, named: "Navigation, \(appearance)")
        #expect(appearance.matches(picture))
        try #require(shows("Not secure"))
        try app.performAccessibilityAudit { app.isSystemContainer($0) }
        app.typeKey(.leftArrow, modifierFlags: [.option, .command])
        try #require(shows("one.example"))
        app.typeKey(.rightArrow, modifierFlags: [.option, .command])
        try #require(shows("two.example"))
        app.typeKey("r", modifierFlags: .command)
        #expect(shows("Saved page 2 reloads 1"))
    }
}
