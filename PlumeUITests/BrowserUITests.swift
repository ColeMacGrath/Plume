import AppKit
import Testing
import XCUIAutomation

/// Verifies that a local document reaches the window and closes from the keyboard.
@MainActor struct BrowserUITests {
    #if PLUME_STORE
        /// Whether to repeat a test in Chromium.
        ///
        /// The App Store version only has WebKit.
        nonisolated private static let chromiumToo = [false]
    #else
        /// Whether to repeat a test in Chromium.
        nonisolated private static let chromiumToo = [true, false]
    #endif

    #if !PLUME_STORE
        /// Checks one-use consent and cancellation in an isolated, simulated session.
        @Test(arguments: Appearance.allCases)
        func assistantConsent(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-assistant", "YES"]
            if appearance == .dark { app.launchArguments += ["-AppleLanguages", "(es)"] }
            app.launch()
            defer { app.terminate() }
            let allow = app.buttons["allowAssistant"]
            try #require(allow.waitForExistence(timeout: 10))
            try #require(app.displaysAuthority("birds.example"))
            #expect(!app.webViews.firstMatch.exists)
            let restore = try app.sizeDocumentForAudit(narrow: appearance == .dark)
            defer { restore() }
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Assistant \(appearance)")
            try app.performAccessibilityAuditAtAnyScale()
            if appearance == .light {
                allow.click()
                try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
            } else {
                app.typeKey(.escape, modifierFlags: [])
                #expect(!app.webViews.firstMatch.exists)
            }
            #expect(allow.waitForNonExistence(timeout: 3))
            #expect(app.buttons["endSession"].isEnabled)
        }

        /// Automatic mode must leave a visible way to revoke access and restore manual consent.
        @Test(arguments: Appearance.allCases)
        func automaticBrowsing(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-assistant", "YES"]
            if appearance == .dark { app.launchArguments += ["-AppleLanguages", "(es)", "-uitest-still", "YES"] }
            app.launch()
            defer { app.terminate() }
            let toggle = app.checkBoxes["automaticBrowsing"]
            try #require(toggle.waitForExistence(timeout: 10))
            let restore = try app.sizeDocumentForAudit(narrow: appearance == .dark)
            defer { restore() }
            // The contrast audit samples the screen. Leave the center clear for system dialogs.
            let window = app.windows.firstMatch
            let original = window.frame.minX
            func move(to x: CGFloat) {
                let distance = x - window.frame.minX
                guard abs(distance) > 2 else { return }
                let handle = window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0))
                    .withOffset(CGVector(dx: 0, dy: 8))
                handle.click(forDuration: 0.2, thenDragTo: handle.withOffset(CGVector(dx: distance, dy: 0)))
            }
            if let screen = NSScreen.main?.visibleFrame, screen.width > window.frame.width * 1.5,
                screen.contains(CGPoint(x: window.frame.midX, y: screen.midY))
            {
                move(to: screen.minX + 24)
            }
            defer { if window.exists { move(to: original) } }
            let scripts = app.checkBoxes["sessionScripts"]
            #expect(!scripts.exists)
            toggle.click()
            try #require(scripts.waitForExistence(timeout: 3))
            #expect(scripts.value as? Int == 1)
            scripts.click()
            #expect(scripts.value as? Int == 0)
            scripts.click()
            #expect(scripts.value as? Int == 1)
            app.buttons["allowAssistant"].click()
            let manual = app.buttons["manualAssistant"]
            try #require(manual.waitForExistence(timeout: 5))
            try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
            #expect(app.buttons["endSession"].isHittable)
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Assistant auto \(appearance)")
            try app.performAccessibilityAuditAtAnyScale()
            manual.click()
            #expect(manual.waitForNonExistence(timeout: 3))
            #expect(app.buttons["endSession"].isHittable)
        }

        /// Submits an offline form using real Chromium in each appearance.
        @Test(arguments: Appearance.allCases)
        func chromiumFixture(appearance: Appearance) async throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-chromium", "http://127.0.0.1:18081/fixture"]
            app.launch()
            defer { app.terminate() }
            let page = app.descendants(matching: .any)["chromiumDocument"].firstMatch
            try #require(page.waitForExistence(timeout: 15))
            for _ in 0..<100 where page.value as? String != "Tidal pools" {
                try await Task.sleep(for: .milliseconds(100))
            }
            try #require(page.value as? String == "Tidal pools")
            page.click()
            app.typeText("tide\n")
            for _ in 0..<100 where page.value as? String != "Form received" {
                try await Task.sleep(for: .milliseconds(100))
            }
            try #require(page.value as? String == "Form received")
            let window = app.windows.firstMatch
            let inset = page.frame.minX - window.frame.minX
            #expect(inset > 150)
            var rendered = false
            for _ in 0..<12 {
                let shot = page.screenshot()
                if let pixels = NSBitmapImageRep(data: shot.pngRepresentation),
                    let color = pixels.colorAt(x: 12, y: 50)?.usingColorSpace(.sRGB),
                    color.greenComponent > color.redComponent + 0.2
                {
                    rendered = true
                    break
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            #expect(rendered)
            // The fixture draws a 32 CSS pixel green border. Check the actual pixels after each command.
            func waitForBand(_ width: CGFloat) async throws -> Bool {
                for _ in 0..<15 {
                    if let bitmap = NSBitmapImageRep(data: page.screenshot().pngRepresentation) {
                        let ratio = CGFloat(bitmap.pixelsWide) / page.frame.width
                        let end = (0..<min(256, bitmap.pixelsWide)).first { x in
                            guard let pixel = bitmap.colorAt(x: x, y: Int(50 * ratio))?.usingColorSpace(.sRGB) else {
                                return true
                            }
                            return pixel.greenComponent < pixel.redComponent + 0.2
                        }
                        if let end, abs(CGFloat(end) / ratio - width) < 1.4 { return true }
                    }
                    try await Task.sleep(for: .milliseconds(80))
                }
                return false
            }
            if appearance == .light {
                try #require(try await waitForBand(32))
                app.typeKey("=", modifierFlags: [.command, .shift])
                try #require(try await waitForBand(35.2))
                app.typeKey("=", modifierFlags: .command)
                try #require(try await waitForBand(40))
                app.typeKey("-", modifierFlags: .command)
                try #require(try await waitForBand(35.2))
                app.typeKey("0", modifierFlags: .command)
                #expect(try await waitForBand(32))
            }
            Attachment.record(window.screenshot().image, named: "Chromium \(appearance)")
            try app.performAccessibilityAuditAtAnyScale()
        }

        /// Another app finds a Chromium page's parts by name and kind, and can press one.
        @Test(arguments: Appearance.allCases)
        func chromiumReading(appearance: Appearance) async throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-chromium", "reading"]
            app.launch()
            defer { app.terminate() }
            let page = app.descendants(matching: .any)["chromiumDocument"].firstMatch
            try #require(page.waitForExistence(timeout: 15))
            // The notice leaves after a few seconds. The pointer keeps it still, so the audit never samples a fading one.
            let notice = app.buttons["Dismiss"].firstMatch
            try #require(notice.waitForExistence(timeout: 5))
            notice.hover()
            let book = page.buttons["Book"]
            try #require(book.waitForExistence(timeout: 15))
            #expect(page.links["Heron walks"].exists)
            #expect(page.staticTexts["Leaves at nine"].exists)
            #expect(page.textFields["Name on the ticket"].value as? String == "Ada")
            #expect(!page.buttons["Sold out"].isEnabled)
            #expect(page.staticTexts["Harbour map"].waitForExistence(timeout: 5))
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Chromium reading \(appearance)")
            try app.performAccessibilityAuditAtAnyScale()
            book.click()
            for _ in 0..<50 where page.value as? String != "Pressed near" {
                try await Task.sleep(for: .milliseconds(100))
            }
            #expect(page.value as? String == "Pressed near")
        }

        /// A Chromium page with unsent work stays until the person agrees to leave it.
        @Test func chromiumLeaveWarning() async throws {
            let app = XCUIApplication.freshPlume(in: .light)
            app.launchArguments += ["-uitest-chromium", "unsent"]
            app.launch()
            defer { app.terminate() }
            let page = app.descendants(matching: .any)["chromiumDocument"].firstMatch
            try #require(page.waitForExistence(timeout: 15))
            func waitForTitle(_ title: String) async throws {
                for _ in 0..<100 where page.value as? String != title { try await Task.sleep(for: .milliseconds(100)) }
                try #require(page.value as? String == title)
            }
            try await waitForTitle("Untouched")
            page.click()
            try await waitForTitle("Unsent draft")
            app.typeKey("r", modifierFlags: .command)
            let stay = app.buttons["Stay"]
            try #require(stay.waitForExistence(timeout: 5))
            stay.click()
            try #require(stay.waitForNonExistence(timeout: 5))
            try await waitForTitle("Unsent draft")
            app.typeKey("r", modifierFlags: .command)
            let leave = app.buttons["Leave page"]
            try #require(leave.waitUntilReady(timeout: 5))
            leave.click()
            try await waitForTitle("Untouched")
        }

        /// A real pointer drags a card inside a page, and lets go where the page refuses it and where it takes it.
        @Test(arguments: Appearance.allCases)
        func chromiumDrag(appearance: Appearance) async throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-chromium", "drag"]
            app.launch()
            defer { app.terminate() }
            let page = app.descendants(matching: .any)["chromiumDocument"].firstMatch
            try #require(page.waitForExistence(timeout: 15))
            func waitForTitle(_ title: String) async throws {
                for _ in 0..<100 where page.value as? String != title { try await Task.sleep(for: .milliseconds(100)) }
                try #require(page.value as? String == title)
            }
            try await waitForTitle("Ready")
            try app.waitForSafeBrowsingNotice()
            let corner = page.coordinate(withNormalizedOffset: .zero)
            let card = corner.withOffset(CGVector(dx: 100, dy: 60))
            let outside = corner.withOffset(CGVector(dx: 400, dy: 450))
            card.click(forDuration: 0.2, thenDragTo: outside, withVelocity: .default, thenHoldForDuration: 0.3)
            try await waitForTitle("Returned")
            let tray = corner.withOffset(CGVector(dx: 100, dy: 260))
            card.click(forDuration: 0.2, thenDragTo: tray, withVelocity: .default, thenHoldForDuration: 0.3)
            try await waitForTitle("Dropped heron")
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Chromium drag \(appearance)")
        }

        /// A website's Print button and Command-P both open the Mac's print panel over a Chromium page.
        ///
        /// macOS may ask about local devices while the panel looks for printers. Never send keys that could answer it.
        @Test(arguments: Appearance.allCases)
        func chromiumPrint(appearance: Appearance) async throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-chromium", "print"]
            app.launch()
            defer { app.terminate() }
            let page = app.descendants(matching: .any)["chromiumDocument"].firstMatch
            try #require(page.waitForExistence(timeout: 15))
            for _ in 0..<100 where page.value as? String != "Ticket" { try await Task.sleep(for: .milliseconds(100)) }
            let sheet = app.windows.firstMatch.sheets.firstMatch
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            #expect(sheet.waitForExistence(timeout: 10))
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Chromium print \(appearance)")
            sheet.buttons["Cancel"].click()
            #expect(sheet.waitForNonExistence(timeout: 5))
            app.typeKey("p", modifierFlags: .command)
            #expect(sheet.waitForExistence(timeout: 10))
            sheet.buttons["Cancel"].click()
            #expect(sheet.waitForNonExistence(timeout: 5))
            #expect(!app.staticTexts["Couldn’t finish printing or saving. Check the page and try again."].exists)
        }

        /// A Chromium page answers the keyboard before anyone clicks it.
        @Test func chromiumKeyboard() async throws {
            let app = XCUIApplication.freshPlume(in: .light)
            app.launchArguments += ["-uitest-chromium", "spelling"]
            app.launch()
            defer { app.terminate() }
            let page = app.descendants(matching: .any)["chromiumDocument"].firstMatch
            try #require(page.waitForExistence(timeout: 15))
            for _ in 0..<100 where page.value as? String != "Ready" { try await Task.sleep(for: .milliseconds(100)) }
            for _ in 0..<5 where page.value as? String != "Heard" {
                app.typeKey(.pageDown, modifierFlags: [])
                try await Task.sleep(for: .milliseconds(500))
            }
            #expect(page.value as? String == "Heard")
        }

        /// Typing marks a misspelled word, and its menu corrects it.
        ///
        /// An ordinary spot offers navigation instead.
        @Test(arguments: Appearance.allCases)
        func chromiumMenu(appearance: Appearance) async throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-chromium", "spelling"]
            app.launch()
            defer { app.terminate() }
            let page = app.descendants(matching: .any)["chromiumDocument"].firstMatch
            try #require(page.waitForExistence(timeout: 15))
            func waitForTitle(_ title: String) async throws {
                for _ in 0..<100 where page.value as? String != title { try await Task.sleep(for: .milliseconds(100)) }
                try #require(page.value as? String == title)
            }
            try await waitForTitle("Ready")
            try app.waitForSafeBrowsingNotice()
            let corner = page.coordinate(withNormalizedOffset: .zero)
            let word = corner.withOffset(CGVector(dx: 60, dy: 36))
            // Chromium ignores a press that comes right after a page loads, so press until the field has the keyboard.
            for _ in 0..<5 where page.value as? String != "Focused" {
                word.click()
                try await Task.sleep(for: .milliseconds(500))
            }
            try await waitForTitle("Focused")
            app.enter("Recieve it")
            let fix = app.menuItems["Receive"].firstMatch
            // The Mac checks a word shortly after it is typed.
            for _ in 0..<5 where !fix.exists {
                try await Task.sleep(for: .seconds(1))
                word.rightClick()
                if !fix.waitForExistence(timeout: 2) { app.typeKey(.escape, modifierFlags: []) }
            }
            try #require(fix.exists)
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Chromium menu \(appearance)")
            fix.click()
            try await waitForTitle("Receive it")
            corner.withOffset(CGVector(dx: 300, dy: 400)).rightClick()
            let reload = app.menuItems.matching(NSPredicate(format: "title == 'Reload'")).firstMatch
            #expect(reload.waitForExistence(timeout: 5))
            app.typeKey(.escape, modifierFlags: [])
        }
    #endif

    /// Signs in on a made-up page, saves the login, then fills it with the keyboard.
    @Test(arguments: Appearance.allCases, chromiumToo)
    func savedLogin(appearance: Appearance, chromium: Bool) async throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += chromium ? ["-uitest-chromium", "login"] : ["-uitest-login"]
        app.launch()
        defer { app.terminate() }
        let page = chromium ? app.descendants(matching: .any)["chromiumDocument"].firstMatch : app.webViews.firstMatch
        try #require(page.waitForExistence(timeout: 15))
        func waitForTitle(_ title: String) async throws {
            func shown() -> Bool { chromium ? page.value as? String == title : app.webViews[title].firstMatch.exists }
            for _ in 0..<100 where !shown() { try await Task.sleep(for: .milliseconds(100)) }
            try #require(shown())
        }
        try await waitForTitle("Ready")
        #if !PLUME_STORE
            if chromium { try app.waitForSafeBrowsingNotice() }
        #endif
        let corner = page.coordinate(withNormalizedOffset: .zero)
        let search = corner.withOffset(CGVector(dx: 120, dy: 126))
        let name = corner.withOffset(CGVector(dx: 120, dy: 179))
        let passwords = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Passwords…'")).firstMatch
        search.click()
        #expect(!passwords.waitForExistence(timeout: 1))
        name.click()
        try #require(passwords.waitForExistence(timeout: 5))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Login choices \(appearance) \(chromium)")
        if appearance == .dark {
            // The native card, where macOS offers Apple Passwords.
            passwords.click()
            try #require(app.secureTextFields["Password"].waitForExistence(timeout: 5))
            app.enter("robin\tmarsh wren")
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Login card \(chromium)")
            let fill = app.buttons["Fill"]
            try #require(fill.waitUntilReady())
            fill.click()
        } else {
            app.enter("robin\tmarsh wren")
        }
        #expect(passwords.waitForNonExistence(timeout: 2))
        try await waitForTitle("Filled robin 10")
        app.typeText("\r")
        try await waitForTitle("Signed in")
        let save = app.buttons["saveLogin"].firstMatch
        try #require(save.waitUntilReady(timeout: 8))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Save login \(appearance) \(chromium)")
        try app.performAccessibilityAuditAtAnyScale()
        save.click()
        #expect(save.waitForNonExistence(timeout: 5))

        corner.withOffset(CGVector(dx: 70, dy: 126)).click()
        try await waitForTitle("Ready")
        name.click()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'robin'")).firstMatch
        try #require(saved.waitForExistence(timeout: 5))
        app.typeKey(.downArrow, modifierFlags: [])
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Saved login \(appearance) \(chromium)")
        app.typeKey(.return, modifierFlags: [])
        try await waitForTitle("Filled robin 10")
        #expect(!saved.exists)

        app.typeKey(",", modifierFlags: .command)
        app.buttons["Privacy"].firstMatch.click()
        let settings = app.windows["Privacy"]
        try #require(settings.waitForExistence(timeout: 5))
        let show = settings.buttons["Show"].firstMatch
        for _ in 0..<6 where !show.isHittable { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -300) }
        show.click()
        #expect(settings.staticTexts["marsh wren"].waitForExistence(timeout: 4))
        Attachment.record(settings.screenshot().image, named: "Login settings \(appearance) \(chromium)")
        settings.buttons["Remove"].firstMatch.click()
        #expect(settings.staticTexts["No saved logins in this space."].waitForExistence(timeout: 4))
    }

    /// Creates a passkey on a made-up page, then signs in from the name field and from a card.
    @Test(arguments: Appearance.allCases, chromiumToo)
    func passkey(appearance: Appearance, chromium: Bool) async throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += chromium ? ["-uitest-chromium", "passkey"] : ["-uitest-passkey"]
        app.launch()
        defer { app.terminate() }
        let page = chromium ? app.descendants(matching: .any)["chromiumDocument"].firstMatch : app.webViews.firstMatch
        try #require(page.waitForExistence(timeout: 15))
        func waitForTitle(_ title: String) async throws {
            func shown() -> Bool { chromium ? page.value as? String == title : app.webViews[title].firstMatch.exists }
            for _ in 0..<100 where !shown() { try await Task.sleep(for: .milliseconds(100)) }
            try #require(shown())
        }
        try await waitForTitle("Ready")
        #if !PLUME_STORE
            if chromium { try app.waitForSafeBrowsingNotice() }
        #endif
        let corner = page.coordinate(withNormalizedOffset: .zero)
        let make = corner.withOffset(CGVector(dx: 120, dy: 58))
        make.click()
        let create = app.buttons["Create Passkey"].firstMatch
        try #require(create.waitUntilReady(timeout: 5))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Passkey \(appearance) \(chromium)")
        try app.performAccessibilityAuditAtAnyScale()
        create.click()
        try await waitForTitle("Created")

        corner.withOffset(CGVector(dx: 120, dy: 166)).click()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'robin'")).firstMatch
        try #require(row.waitForExistence(timeout: 5))
        app.typeKey(.downArrow, modifierFlags: [])
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Passkey row \(appearance) \(chromium)")
        // Return never accepts a passkey, because it could have been meant for the page.
        app.typeKey(.return, modifierFlags: [])
        #expect(!row.waitForNonExistence(timeout: 1))
        try #require(row.waitUntilReady())
        row.click()
        try await waitForTitle("Picked")

        corner.withOffset(CGVector(dx: 120, dy: 112)).click()
        try #require(row.waitForExistence(timeout: 5))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Passkey choice \(appearance) \(chromium)")
        let use = app.buttons["Sign in"].firstMatch
        try #require(use.waitUntilReady())
        use.click()
        try await waitForTitle("Verified")

        // A site can't tell a refusal from anything else.
        corner.withOffset(CGVector(dx: 120, dy: 112)).click()
        try #require(row.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        try await waitForTitle("NotAllowedError")

        app.typeKey(",", modifierFlags: .command)
        app.buttons["Privacy"].firstMatch.click()
        let settings = app.windows["Privacy"]
        try #require(settings.waitForExistence(timeout: 5))
        let remove = settings.buttons["Remove"].firstMatch
        for _ in 0..<6 where !remove.isHittable { settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -300) }
        Attachment.record(settings.screenshot().image, named: "Passkey settings \(appearance) \(chromium)")
        remove.click()
        let confirm = settings.buttons["Remove Passkey"].firstMatch
        try #require(confirm.waitForExistence(timeout: 4))
        confirm.click()
        #expect(settings.staticTexts["No saved logins in this space."].waitForExistence(timeout: 4))
    }

    #if !PLUME_STORE
        /// A refused request for protected playback offers WebKit quietly, and only a click switches the tab.
        @Test(arguments: Appearance.allCases, ["Not Now", "playbackOnce", "playbackAlways"])
        func protectedPlayback(appearance: Appearance, choice: String) async throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-chromium", "playback"]
            app.launch()
            defer { app.terminate() }
            let page = app.descendants(matching: .any)["chromiumDocument"].firstMatch
            try #require(page.waitForExistence(timeout: 15))
            let card = app.buttons["playbackOnce"].firstMatch
            try #require(card.waitUntilReady(timeout: 15))
            // A heading isn't among the static texts, so look at everything on the card.
            let title = NSPredicate(format: "label == 'Try this page in WebKit?'")
            let texts = app.groups["Protected playback"].firstMatch.descendants(matching: .any)
            #expect(texts.matching(title).firstMatch.exists)
            // The page stays usable underneath, and nothing moves by itself.
            #expect(page.exists && page.isHittable)
            if choice == "Not Now" {
                // Leave no button highlighted by the last test's pointer.
                page.hover()
                Attachment.record(app.windows.firstMatch.screenshot().image, named: "Protected playback \(appearance)")
                try app.performAccessibilityAuditAtAnyScale()
            }
            app.buttons[choice].firstMatch.click()
            #expect(card.waitForNonExistence(timeout: 5))
            if choice == "Not Now" {
                #expect(page.exists)
            } else {
                #expect(page.waitForNonExistence(timeout: 8))
                #expect(app.webViews.firstMatch.waitForExistence(timeout: 5))
            }
        }

        /// Longer words in the smallest window must leave every choice on screen.
        @Test(arguments: Appearance.allCases)
        func protectedPlaybackInSpanish(appearance: Appearance) throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-chromium", "playback", "-AppleLanguages", "(es)", "-AppleLocale", "es_MX"]
            app.launch()
            defer { app.terminate() }
            let once = app.buttons["playbackOnce"].firstMatch
            try #require(once.waitUntilReady(timeout: 15))
            let restoreSize = try app.sizeDocumentForAudit(narrow: true)
            defer { restoreSize() }
            let window = app.windows.firstMatch.frame
            let dismiss = app.buttons["Ahora no"].firstMatch
            for button in [dismiss, once, app.buttons["playbackAlways"].firstMatch] {
                #expect(button.isHittable && window.contains(button.frame))
            }
            Attachment.record(
                app.windows.firstMatch.screenshot().image, named: "Protected playback Spanish \(appearance)")
            try app.performAccessibilityAuditAtAnyScale { issue in
                // The question covers this line of the website, so its picture shows the question instead of the line.
                issue.auditType == .contrast && issue.element?.value as? String == "Tidal pools, episode 3"
            }
            dismiss.click()
            #expect(once.waitForNonExistence(timeout: 5))
        }

        /// Expands a real Chromium page, then returns with Escape and with Plume's own button.
        @Test(arguments: Appearance.allCases)
        func chromiumFullScreen(appearance: Appearance) async throws {
            let app = XCUIApplication.freshPlume(in: appearance)
            app.launchArguments += ["-uitest-chromium", "fullscreen"]
            app.launch()
            defer { app.terminate() }
            let page = app.descendants(matching: .any)["chromiumDocument"].firstMatch
            try #require(page.waitForExistence(timeout: 15))
            func waitForTitle(_ title: String) async throws {
                for _ in 0..<100 where page.value as? String != title { try await Task.sleep(for: .milliseconds(100)) }
                try #require(page.value as? String == title)
            }
            // Chromium rejects the request the page makes on load.
            try await waitForTitle("Refused without a click")
            let small = page.frame
            let exit = app.buttons["Exit full screen (Esc)"]
            #expect(!exit.exists)
            page.click()
            try #require(exit.waitForExistence(timeout: 8))
            try await waitForTitle("Expanded")
            #expect(page.frame.width > small.width && page.frame.height > small.height)
            let site = app.staticTexts["fullScreenSite"]
            #expect(site.value as? String == "plume-call.invalid" || site.label == "plume-call.invalid")
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Chromium full screen \(appearance)")
            if appearance == .dark {
                // The page also tries to cancel Escape.
                app.typeKey(.escape, modifierFlags: [])
            } else {
                exit.click()
            }
            try #require(exit.waitForNonExistence(timeout: 8))
            try await waitForTitle("Returned")
            try #require(app.buttons["Hide Sidebar"].waitForExistence(timeout: 5))
            #expect(abs(page.frame.width - small.width) < 2 && abs(page.frame.height - small.height) < 2)
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Chromium returned \(appearance)")
        }

        /// Changes the space preference with the synthetic upload page in the foreground.
        @Test func currentTabEngine() throws {
            let app = XCUIApplication.freshPlume(in: .light)
            app.launchArguments += ["-uitest-upload", "-uitest-engine-switch"]
            app.launch()
            defer { app.terminate() }
            try #require(app.webViews.firstMatch.staticTexts["Offline file test"].waitForExistence(timeout: 8))
            app.menuBars.menuBarItems["Window"].click()
            let privacy = app.menuItems["Proxy & Kill Switch"].firstMatch
            try #require(privacy.waitForExistence(timeout: 4))
            privacy.click()
            let settings = app.windows["Privacy"]
            try #require(settings.waitForExistence(timeout: 6))
            try #require(settings.staticTexts["Proxy & Hard Kill Switch"].waitForExistence(timeout: 5))
            settings.descendants(matching: .any)["Browser"].firstMatch.click()
            let chromium = settings.descendants(matching: .any)["Chromium"].firstMatch
            try #require(chromium.waitForExistence(timeout: 4))
            Attachment.record(settings.screenshot().image, named: "Space engine selection")
            chromium.click()
            let surface = app.descendants(matching: .any)["chromiumDocument"].firstMatch
            try #require(surface.waitForExistence(timeout: 10))
            #expect(!app.webViews.firstMatch.exists)
        }
    #endif

    @Test(arguments: Appearance.allCases)
    func `Clicks preserve a pending split and a sidebar drop pairs a pin`(
        appearance: Appearance
    ) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-sidebar", "YES"]
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let title = app.webViews.firstMatch.staticTexts["Winter in the tide pools"]
        try #require(title.waitForExistence(timeout: 10))
        #expect(app.buttons["New tab"].isHittable)
        #expect(!app.buttons["Split view"].exists)
        #expect(!app.buttons["rectangle.split.2x1"].exists)
        let source = app.buttons["tab-7"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        source.click(
            forDuration: 0.25, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.6)))
        let leading = app.buttons["firstSide"]
        let trailing = app.buttons["secondSide"]
        try #require(leading.waitForExistence(timeout: 5))
        #expect(!trailing.exists)
        app.buttons["tab-8"].click()
        try #require(leading.waitForNonExistence(timeout: 5))
        try #require(app.webViews.firstMatch.staticTexts["How sea stars heal"].waitForExistence(timeout: 8))
        #expect(!trailing.exists)
        app.buttons["tab-4"].click(forDuration: 0.25, thenDragTo: app.buttons["tab-7"])
        try #require(trailing.waitForExistence(timeout: 5))
        try #require(app.buttons["tab-4"].isSelected)
        #expect(trailing.isSelected)
        app.buttons["swapSides"].click()
        #expect(leading.isSelected)
        #expect(app.buttons["tab-4"].isSelected)
        try app.performAccessibilityAuditAtAnyScale()
        app.buttons["ungroupTabs"].click()
        #expect(leading.waitForNonExistence(timeout: 5))
        #expect(app.buttons["tab-7"].exists)
        #expect(app.buttons["tab-8"].exists)
    }

    @Test(arguments: Appearance.allCases, [false, true])
    func `Drop a second page and give the address to the active side`(
        appearance: Appearance, onLeft: Bool
    ) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-sidebar", "YES"]
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let title = app.webViews.staticTexts["Winter in the tide pools"].firstMatch
        try #require(title.waitForExistence(timeout: 10))
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        let drop = window.coordinate(withNormalizedOffset: CGVector(dx: onLeft ? 0.41 : 0.8, dy: 0.6))
        app.typeKey("2", modifierFlags: [.control, .command])
        try #require(app.buttons["firstSide"].waitForExistence(timeout: 5))
        #expect(!app.buttons["secondSide"].exists)
        let incoming = app.buttons["tab-8"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        incoming.click(forDuration: 0.25, thenDragTo: drop)
        let leading = app.buttons["firstSide"]
        let trailing = app.buttons["secondSide"]
        try #require(trailing.waitForExistence(timeout: 4))
        try #require(app.webViews.staticTexts["How sea stars heal"].firstMatch.waitForExistence(timeout: 8))
        let added = onLeft ? leading : trailing
        let original = onLeft ? trailing : leading
        #expect(added.isSelected)
        #expect(!original.isSelected)
        let pane = app.groups["rightPane"].firstMatch
        try #require(pane.waitForExistence(timeout: 4))
        let width = trailing.frame.width
        let divider = pane.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: -0.5, dy: 0))
        divider.click(forDuration: 0.2, thenDragTo: divider.withOffset(CGVector(dx: 36, dy: 0)))
        #expect(trailing.frame.width < width)
        #expect(app.groups["Left pane"].firstMatch.exists)
        #expect(app.groups["Right pane"].firstMatch.exists)
        original.click()
        try #require(title.waitForExistence(timeout: 5))
        #expect(original.isSelected)
        let lastHeading = app.webViews.staticTexts["Colors of the shore"].firstMatch
        try #require(lastHeading.waitForExistence(timeout: 5))
        if lastHeading.frame.maxY > window.frame.maxY {
            title.scroll(byDeltaX: 0, deltaY: -65)
        }
        #expect(window.frame.contains(title.frame))
        #expect(window.frame.contains(lastHeading.frame))
        Attachment.record(window.screenshot().image, named: "Resized split, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey("1", modifierFlags: [.control, .command])
        #expect(added.isSelected)
        app.typeKey("k", modifierFlags: [.option, .command])
        try #require(trailing.waitForNonExistence(timeout: 5))
        #expect(title.waitForExistence(timeout: 5))
    }

    @Test(arguments: Appearance.allCases)
    func `The sign-in surface identifies the document and supports keyboard cancellation`(appearance: Appearance) throws
    {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-preview-login", "YES"]
        app.launch()
        defer { app.terminate() }
        try #require(app.staticTexts["tidewater.example"].firstMatch.waitForExistence(timeout: 8))
        try #require(app.webViews.firstMatch.waitForExistence(timeout: 8))
        #expect(!app.buttons["New tab"].exists)
        #expect(app.buttons["Cancel"].isEnabled)
        // The sample page is longer than the window, and what lies below its edge can't be measured.
        try app.performAccessibilityAuditAtAnyScale { app.isClipped($0, in: app.windows.firstMatch) }
        app.typeKey(.escape, modifierFlags: [])
        #expect(app.windows.firstMatch.waitForNonExistence(timeout: 5))
    }

    private func launchLocalSignIn(_ app: XCUIApplication, reply: String) throws -> XCUIElement {
        app.launchArguments += ["-preview-login", "YES", "-uitest-local-sign-in", reply]
        app.launch()
        let agree = app.buttons["Continue"].firstMatch
        try #require(agree.waitForExistence(timeout: 8))
        #expect(app.displaysAuthority("localhost:54545"))
        return agree
    }

    /// Audits the window.
    ///
    /// As with the other sign-in question, one parent mismatch names no element. Findings about a real one still fail.
    private func auditLocalSignIn(_ app: XCUIApplication) throws {
        try app.performAccessibilityAuditAtAnyScale { $0.auditType == .parentChild && $0.element == nil }
    }

    @Test(arguments: Appearance.allCases)
    func `Refusing a sign-in for an app on this Mac sends nothing and stays readable`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        defer { app.terminate() }
        _ = try launchLocalSignIn(app, reply: "accepted")
        #expect(app.descendants(matching: .any)["Finish signing in to an app?"].firstMatch.exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Local sign-in question, \(appearance)")
        try auditLocalSignIn(app)
        app.typeKey(.escape, modifierFlags: [])
        // The result is a heading, which `firstMatch` doesn’t count as a static text on the Mac.
        try #require(app.staticTexts["Nothing was sent to the app"].waitForExistence(timeout: 5))
        // The result is Plume’s own page, so no website’s address stays above it.
        #expect(!app.displaysAuthority("tidewater.example"))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Local sign-in refused, \(appearance)")
        try auditLocalSignIn(app)
        #expect(!app.windows.firstMatch.waitForNonExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        #expect(app.windows.firstMatch.waitForNonExistence(timeout: 5))
    }

    @Test func `A delivered sign-in shows its result and closes the window by itself`() throws {
        let app = XCUIApplication.freshPlume(article: false)
        defer { app.terminate() }
        let agree = try launchLocalSignIn(app, reply: "accepted")
        try #require(agree.wait(for: \.isEnabled, toEqual: true, timeout: 3))
        agree.click()
        #expect(app.staticTexts["Sign-in sent to the app"].waitForExistence(timeout: 2))
        #expect(app.windows.firstMatch.waitForNonExistence(timeout: 6))
    }

    @Test func `A silent app leaves its Spanish explanation open`() throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launchArguments += [
            "-preview-login", "YES", "-uitest-local-sign-in", "silent", "-AppleLanguages", "(es)", "-AppleLocale",
            "es_MX",
        ]
        app.launch()
        defer { app.terminate() }
        let agree = app.buttons["Continuar"].firstMatch
        try #require(agree.waitForExistence(timeout: 8))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Local sign-in question, Spanish")
        try #require(agree.wait(for: \.isEnabled, toEqual: true, timeout: 3))
        agree.click()
        try #require(app.staticTexts["La app no respondió"].waitForExistence(timeout: 5))
        #expect(!app.windows.firstMatch.waitForNonExistence(timeout: 3))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Local sign-in unanswered, Spanish")
    }

    @Test(arguments: Appearance.allCases)
    func `A share menu can be dismissed without sending a link`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-upload", "YES"]
        app.launch()
        defer { app.terminate() }
        let share = app.buttons["sharePage"]
        try #require(share.waitForExistence(timeout: 8))
        share.click()
        try #require(app.menus.firstMatch.waitForExistence(timeout: 4) || app.popovers.firstMatch.exists)
        app.typeKey(.escape, modifierFlags: [])
        #expect(share.isHittable)
    }

    @Test(arguments: ["Print…", "Save Full Page as PDF…"])
    func `Printing and PDF export require a user decision and respect cancellation`(name: String) throws {
        let app = XCUIApplication.freshPlume()
        app.launch()
        defer { app.terminate() }
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        app.menuBars.menuBarItems["File"].click()
        let item = app.menuItems[name].firstMatch
        try #require(item.waitForExistence(timeout: 3))
        try #require(item.isEnabled)
        item.click()
        try #require(app.sheets.firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        try #require(app.sheets.firstMatch.waitForNonExistence(timeout: 4))
        #expect(app.webViews.firstMatch.staticTexts["Flight feathers"].exists)
        app.typeKey("n", modifierFlags: [.command, .shift])
        try #require(app.descendants(matching: .any)["privateWindow"].firstMatch.waitForExistence(timeout: 5))
        // An empty window offers nothing anyway. The rule counts with a page that has finished loading.
        try app.openPrivatePage()
        app.menuBars.menuBarItems["File"].click()
        try #require(item.waitForExistence(timeout: 3))
        #expect(!item.isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        #expect(!app.sheets.firstMatch.exists)
    }

    /// The two matches never fit in one window, so the visible one shows which way Find went.
    @Test func `Find moves to the next match and back`() throws {
        let page = """
            <!doctype html><html lang=en><title>Two nests</title><style>body{font:20px system-ui;margin:60px}
            div{height:4000px}</style><h1>Nest of the wren</h1><div></div><h1>Nest of the robin</h1></html>
            """
        let app = XCUIApplication.freshPlume()
        app.launchArguments += [
            "-uitest-page", try #require(page.addingPercentEncoding(withAllowedCharacters: .alphanumerics)),
        ]
        app.launch()
        defer { app.terminate() }
        let web = app.webViews.firstMatch
        // Only a page with an address shows the test's own document.
        try #require(web.waitForExistence(timeout: 8))
        app.typeKey("l", modifierFlags: .command)
        app.textFields["address"].enter("nests.example")
        app.typeKey(.return, modifierFlags: [])
        let wren = web.staticTexts["Nest of the wren"].firstMatch
        let robin = web.staticTexts["Nest of the robin"].firstMatch
        try #require(wren.waitForExistence(timeout: 8))
        func shows(_ text: XCUIElement, not other: XCUIElement) -> Bool {
            // A page reports its whole length as its frame, so only the window tells what a person sees.
            let window = app.windows.firstMatch.frame
            let deadline = ContinuousClock.now + .seconds(5)
            while .now < deadline {
                if window.intersects(text.frame), !window.intersects(other.frame) { return true }
            }
            return false
        }
        app.typeKey("f", modifierFlags: .command)
        let field = app.textFields["findOnPage"]
        try #require(field.waitForExistence(timeout: 4))
        field.enter("Nest of")
        try #require(app.images["Match found"].firstMatch.waitForExistence(timeout: 4))
        #expect(shows(wren, not: robin))
        app.typeKey("g", modifierFlags: .command)
        #expect(shows(robin, not: wren), "Next stayed on the first match.")
        app.typeKey("g", modifierFlags: [.command, .shift])
        #expect(shows(wren, not: robin), "Previous stayed on the second match.")
    }

    /// On iPad, the late answer to a tap once closed the search again.
    @Test func `Command-F right after a click in the page keeps Find open`() throws {
        let app = XCUIApplication.freshPlume()
        app.launch()
        defer { app.terminate() }
        let heading = app.webViews.firstMatch.staticTexts["Flight feathers"].firstMatch
        try #require(heading.waitForExistence(timeout: 8))
        heading.click()
        app.typeKey("f", modifierFlags: .command)
        let field = app.textFields["findOnPage"]
        try #require(field.waitForExistence(timeout: 4))
        #expect(!field.waitForNonExistence(timeout: 2))
        app.typeText("feathers")
        #expect(app.images["Match found"].firstMatch.waitForExistence(timeout: 4))
        #expect(field.value as? String == "feathers")
    }

    @Test(arguments: Appearance.allCases)
    func `Find stays above the page and Escape clears the phrase`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launch()
        defer { app.terminate() }
        let article = app.webViews.firstMatch
        try #require(article.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        app.typeKey("f", modifierFlags: .command)
        let field = app.textFields["findOnPage"]
        try #require(field.waitForExistence(timeout: 4))
        app.typeText("feathers")
        try #require(field.value as? String == "feathers")
        try #require(app.images["Match found"].firstMatch.waitForExistence(timeout: 4))
        #expect(field.frame.maxY <= article.frame.minY)
        app.typeKey("g", modifierFlags: .command)
        try #require(app.images["Match found"].firstMatch.waitForExistence(timeout: 4))
        app.typeKey("g", modifierFlags: [.command, .shift])
        try #require(app.images["Match found"].firstMatch.waitForExistence(timeout: 4))
        // Exercise the complete heading as well as the partial selection.
        app.typeKey("a", modifierFlags: .command)
        app.enter("Flight feathers")
        try #require(field.value as? String == "Flight feathers")
        try #require(app.images["Match found"].firstMatch.waitForExistence(timeout: 4))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Find match, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        try #require(field.waitForNonExistence(timeout: 4))
        app.typeKey("f", modifierFlags: .command)
        try #require(field.waitForExistence(timeout: 4))
        #expect((field.value as? String ?? "").isEmpty)
    }

    @Test(arguments: Appearance.allCases)
    func `One progress line stays above the document without a central message`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-preview-status", "loading"]
        app.launch()
        defer { app.terminate() }
        let progress = app.progressIndicators["pageLoadProgress"]
        try #require(progress.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch.frame
        #expect(app.progressIndicators.count == 1)
        #expect(progress.frame.midY < window.minY + window.height / 3)
        #expect(progress.frame.width > window.width * 0.9)
        #expect(!app.staticTexts["Opening page…"].exists)
        try app.performAccessibilityAuditAtAnyScale()
    }

    @Test func localServiceLink() throws {
        let app = XCUIApplication.freshPlume(article: false)
        app.launchArguments += ["-uitest-local-link", "YES"]
        app.launch()
        defer { app.terminate() }
        let field = app.textFields["startSearch"]
        try #require(field.waitForExistence(timeout: 6))
        field.typeText("http")
        field.typeKey(":", modifierFlags: [])
        field.typeText("//172.20.2.3")
        app.typeKey(.return, modifierFlags: [])
        let visit = app.buttons["visitHTTPOnce"]
        try #require(visit.waitUntilReady(timeout: 4))
        visit.click()
        let link = app.webViews.firstMatch.links["Open service"]
        try #require(link.waitForExistence(timeout: 8))
        link.click()
        try #require(visit.waitUntilReady(timeout: 5))
        let destination = app.staticTexts["httpDestination"].firstMatch
        #expect(destination.label == "172.20.2.3:9001" || destination.value as? String == "172.20.2.3:9001")
        visit.click()
        #expect(app.webViews.firstMatch.staticTexts["Service loaded"].waitForExistence(timeout: 8))
    }

    @Test(arguments: Appearance.allCases)
    func routerCertificateRecovery(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-uitest-router-certificate", "YES"]
        app.launch()
        defer { app.terminate() }
        let field = app.textFields["startSearch"]
        func submit() throws {
            try #require(field.waitForExistence(timeout: 6))
            field.typeText("10.0.0.1")
            app.typeKey(.return, modifierFlags: [])
        }
        try submit()
        let review = app.buttons["reviewRouterHTTP"]
        let visit = app.buttons["visitHTTPOnce"]
        try #require(review.waitForExistence(timeout: 6))
        #expect(!visit.exists)
        review.click()
        try #require(visit.waitUntilReady(timeout: 4))
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        try #require(review.waitForExistence(timeout: 4))
        #expect(!visit.exists)
        review.click()
        try #require(visit.waitUntilReady(timeout: 4))
        visit.click()
        let loaded = app.staticTexts["Saved page"]
        try #require(loaded.waitForExistence(timeout: 5))
        // One visit saves nothing, so the next one asks. An exception then opens the page by itself.
        app.typeKey("h", modifierFlags: [.control, .command])
        try submit()
        try #require(review.waitForExistence(timeout: 6))
        review.click()
        let remember = app.buttons["allowHTTPInSpace"]
        try #require(remember.waitUntilReady(timeout: 4))
        remember.click()
        let add = app.buttons["Add Exception"].firstMatch
        try #require(add.waitForExistence(timeout: 4))
        add.click()
        try #require(loaded.waitForExistence(timeout: 5))
        app.typeKey("h", modifierFlags: [.control, .command])
        try submit()
        #expect(loaded.waitForExistence(timeout: 5))
        #expect(!review.exists && !visit.exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Saved exception \(appearance)")
    }

    @Test(arguments: Appearance.allCases)
    func privateHTTP(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launch()
        defer { app.terminate() }
        let field = app.textFields["startSearch"]
        let once = app.buttons["visitHTTPOnce"]
        let remember = app.buttons["allowHTTPInSpace"]
        let loaded = app.staticTexts["Saved page"]
        func submit() throws {
            try #require(field.waitForExistence(timeout: 6))
            field.typeText("http")
            field.typeKey(":", modifierFlags: [])
            field.typeText("//192.168.1.1")
            try #require(field.value as? String == "http://192.168.1.1")
            app.typeKey(.return, modifierFlags: [])
        }
        try submit()
        try #require(once.waitUntilReady(timeout: 5))
        #expect(remember.isHittable)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Router \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        once.click()
        try #require(loaded.waitForExistence(timeout: 5))
        app.typeKey("h", modifierFlags: [.control, .command])
        try submit()
        try #require(remember.waitUntilReady(timeout: 5))
        remember.click()
        let add = app.buttons["Add Exception"].firstMatch
        try #require(add.waitForExistence(timeout: 4))
        app.typeKey(.escape, modifierFlags: [])
        try #require(add.waitForNonExistence(timeout: 4))
        #expect(once.isHittable)
        remember.click()
        try #require(add.waitForExistence(timeout: 4))
        add.click()
        try #require(loaded.waitForExistence(timeout: 5))
        app.typeKey("h", modifierFlags: [.control, .command])
        try submit()
        #expect(loaded.waitForExistence(timeout: 5))
        #expect(!once.exists)
    }

    @Test(arguments: Appearance.allCases)
    func `The HTTP warning has a complete heading and a safe escape`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance, article: false)
        app.launchArguments += ["-preview-status", "upgrade"]
        app.launch()
        defer { app.terminate() }
        let heading = app.descendants(matching: .any)["recoveryHeading"].firstMatch
        try #require(heading.waitForExistence(timeout: 5))
        #expect(
            heading.label == "This connection would be public"
                || heading.value as? String == "This connection would be public")
        #expect(app.buttons["visitHTTPOnce"].isHittable)
        #expect(app.buttons["allowHTTPInSpace"].isHittable)
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        #expect(heading.waitForNonExistence(timeout: 4))
        #expect(!app.webViews.firstMatch.exists)
    }

    @Test(arguments: Appearance.allCases)
    func `Default pages keep their words and their way out in a small window`(appearance: Appearance) throws {
        let pages: [(String, String, String?)] = [
            ("notFound", "No page by that name.", "Go back"),
            ("terminated", "This page stopped unexpectedly.", "Retry with hardened browsing"),
            ("sent", "Sign-in sent to the app", nil),
            ("file", "Couldn’t open this HTML file", nil),
        ]
        #if PLUME_STORE
            // The App Store version makes no Safe Browsing lookups, so it has no page about them.
            let warnings: [(String, String, String?)] = []
        #else
            let warnings = [("suspectedThreat", "This site may be dangerous.", Optional("Open new tab"))]
        #endif
        for (screen, title, button) in pages + warnings {
            let app = XCUIApplication.freshPlume(in: appearance, article: false)
            app.launchArguments += ["-preview-status", screen]
            app.launch()
            defer { app.terminate() }
            let window = app.windows.firstMatch
            let heading = app.staticTexts["recoveryHeading"]
            try #require(heading.waitForExistence(timeout: 8))
            #expect(heading.label == title || heading.value as? String == title)
            let restore = try app.sizeDocumentForAudit(narrow: true)
            defer { restore() }
            #expect(window.frame.contains(heading.frame))
            let picture = window.screenshot()
            Attachment.record(picture.image, named: "Small \(screen), \(appearance)")
            if let button { #expect(app.buttons[button].isHittable) }
            try app.performAccessibilityAuditAtAnyScale()
            if screen == "notFound" {
                #expect(app.buttons["Open birds.example"].isHittable)
                app.typeKey(.escape, modifierFlags: [])
                #expect(heading.waitForNonExistence(timeout: 4))
            }
            if screen == "terminated" {
                #expect(app.buttons["Close tab"].isHittable)
                app.typeKey(.return, modifierFlags: [])
                // The second stop suggests no other try.
                #expect(app.buttons["Open new tab"].waitForExistence(timeout: 4))
                #expect(!app.buttons["recoveryRetry"].exists && app.buttons["Close tab"].isHittable)
            }
        }
    }

    @Test(arguments: Appearance.allCases)
    func `The long message scrolls between its site and its response`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-preview-status", "long"]
        app.launch()
        defer { app.terminate() }
        let body = app.descendants(matching: .any)["messageScroll"].firstMatch
        try #require(body.waitForExistence(timeout: 5))
        let ok = app.buttons["OK"].firstMatch
        let sentence = "Look for the small shorebirds beside the water. "
        let message = String(String(repeating: sentence, count: 12).prefix(512))
        #expect(body.label == message || body.value as? String == message)
        #expect(body.frame.maxY <= ok.frame.minY)
        #expect(ok.isHittable)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Long website message, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey("o", modifierFlags: [.shift, .command])
        #expect(body.waitForNonExistence(timeout: 3))
    }

    @Test(arguments: Appearance.allCases)
    func `Escape restores a previous page after a failed navigation`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-preview-status", "previous"]
        app.launch()
        defer { app.terminate() }
        try #require(app.buttons["Return to previous page"].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        #expect(app.staticTexts["Page restored"].waitForExistence(timeout: 3))
    }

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
        try app.performAccessibilityAuditAtAnyScale()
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
        let restoreSize = try app.sizeDocumentForAudit()
        defer { restoreSize() }
        #expect(!exit.exists)
        enter.click()
        try #require(app.webViews.buttons["Expanded"].waitForExistence(timeout: 8))
        try #require(exit.waitForExistence(timeout: 6))
        defer {
            if app.webViews.buttons["Expanded"].exists { app.typeKey(.escape, modifierFlags: []) }
        }
        let identity = app.staticTexts["fullScreenSite"]
        try #require(identity.waitForExistence(timeout: 5))
        #expect(identity.value as? String == site || identity.label == site)
        #expect(exit.isHittable)
        let notice = app.groups["fullScreenNotice"]
        try #require(notice.exists)
        #expect(notice.staticTexts["Not secure"].exists)
        // Keep the notice visible while the audit reads it. Moving away below must still start dismissal.
        exit.hover()
        try #require(notice.waitForExistence(timeout: 3))
        let shot = notice.screenshot()
        #expect(appearance.matches(shot, sampleLeadingPadding: true))
        Attachment.record(shot.image, named: "Gallery, \(appearance)")
        let bounds = notice.frame
        let page = app.webViews.firstMatch
        let origin = page.frame.origin
        let reveal = page.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: bounds.midX - origin.x, dy: bounds.minY - origin.y + 3))
        try app.performAccessibilityAuditAtAnyScale()
        #expect(exit.exists)
        app.webViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)).hover()
        try #require(exit.waitForNonExistence(timeout: 7))
        if appearance == .dark {
            app.typeKey(.escape, modifierFlags: [])
        } else {
            reveal.hover()
            try #require(exit.waitForExistence(timeout: 3))
            exit.click()
        }
        try #require(exit.waitForNonExistence(timeout: 6))
        let returned = app.webViews.buttons["Returned to page"].waitForExistence(timeout: 6)
        try #require(app.buttons["Hide Sidebar"].waitForExistence(timeout: 4))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Gallery return, \(appearance)")
        try #require(returned)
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
        #expect(!app.buttons["Full-screen video"].exists)
        let window = app.windows.firstMatch
        let original = window.frame
        let field = app.textFields["address"]
        app.typeKey("l", modifierFlags: .command)
        field.enter("unsent search")
        try #require(field.value as? String == "unsent search")
        let inline = try clipWidth(window.screenshot())
        try #require(inline > 0)
        app.menuBars.menuBarItems["Page"].click()
        app.menuItems["Full-screen video"].firstMatch.click()
        let exit = app.buttons["Exit full screen (Esc)"]
        try #require(exit.waitForExistence(timeout: 5))
        #expect(window.frame.height > original.height)
        let full = window.screenshot()
        #expect(try clipWidth(full) > inline)
        Attachment.record(full.image, named: "Video, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        if appearance == .dark {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)).hover()
            try #require(exit.waitForNonExistence(timeout: 7))
            app.typeKey(.escape, modifierFlags: [])
        } else {
            exit.click()
        }
        try #require(exit.waitForNonExistence(timeout: 5))
        try #require(field.waitForExistence(timeout: 5))
        #expect(!app.buttons["Full-screen video"].exists)
        #expect(window.frame.height == original.height)
        #expect(try clipWidth(window.screenshot()) == inline)
        #expect(field.value as? String == "unsent search")
    }

    @Test(arguments: Appearance.allCases)
    func `Recovery explains the safe next action`(appearance: Appearance) throws {
        for (reason, title) in [
            ("offline", "Not a breath of wind."),
            ("unavailable", "Well, that’s a blot."),
            ("unreachable", "Returned to sender."),
            ("certificate", "The connection isn’t secure."),
            ("terminated", "This page stopped unexpectedly."),
            ("notFound", "No page by that name."),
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
            // The heading can cross the middle of the window.
            #expect(appearance.matches(picture, sampleLeadingPadding: true))
            // Nothing may draw attention away from a warning or from a page that stopped.
            #expect(app.buttons["recoveryPlay"].exists == ["offline", "unreachable", "notFound"].contains(reason))
            try app.performAccessibilityAuditAtAnyScale()
            if ["certificate", "notFound"].contains(reason) {
                #expect(!app.buttons["reviewRouterHTTP"].exists)
                #expect(!app.buttons["Try again"].exists)
                #expect(!app.buttons["Return to previous page"].exists)
                let fresh = app.buttons["recoveryNewTab"]
                try #require(fresh.exists)
                fresh.click()
                #expect(heading.waitForNonExistence(timeout: 4))
            } else {
                try #require(app.buttons[reason == "terminated" ? "Retry" : "Try again"].exists)
                #expect(app.buttons["recoveryCloseTab"].exists == (reason == "terminated"))
                app.typeKey(.return, modifierFlags: [])
                try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
            }
        }
    }

    /// Typing a query and leaving without submitting a form must not raise a draft warning.
    @Test func leaveSearch() throws {
        let app = XCUIApplication.freshPlume(in: .light)
        app.launchArguments += ["-uitest-panels", "-uitest-search"]
        app.launch()
        defer { app.terminate() }
        try #require(app.buttons["OK"].waitForExistence(timeout: 10))
        app.typeKey("o", modifierFlags: [.command, .shift])
        let field = app.webViews.firstMatch.searchFields.firstMatch
        try #require(field.waitForExistence(timeout: 5))
        field.click()
        field.typeText("feathers")
        try #require(field.value as? String == "feathers")
        app.typeKey("l", modifierFlags: .command)
        let address = app.textFields["address"]
        address.typeText("next.example")
        address.typeKey(.return, modifierFlags: [])
        #expect(app.webViews.firstMatch.staticTexts["Next offline page"].waitForExistence(timeout: 8))
        #expect(!app.buttons["Stay"].exists)
    }

    @Test(arguments: Appearance.allCases, [false, true])
    func `Answer a website message and protect a draft on navigation`(appearance: Appearance, embedded: Bool) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-panels")
        if embedded { app.launchArguments.append("-uitest-embedded-form") }
        app.launch()
        let window = app.windows.firstMatch
        try #require(app.buttons["OK"].waitForExistence(timeout: 10))
        let alert = window.screenshot()
        Attachment.record(alert.image, named: "Website alert, \(appearance)")
        #expect(appearance.matches(alert))
        try app.performAccessibilityAuditAtAnyScale()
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
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        try #require(stay.waitForNonExistence(timeout: 5))
        #expect((field.value as? String)?.contains("flying") == true)
        visit()
        try #require(stay.waitForExistence(timeout: 5))
        app.typeKey("l", modifierFlags: [.command, .shift])
        #expect(app.webViews.firstMatch.staticTexts["Next offline page"].waitForExistence(timeout: 8))
    }

    @Test(arguments: Appearance.allCases)
    func `A website message stays readable over a page painted against it`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-panels", "-uitest-opposite-page"]
        app.launch()
        defer { app.terminate() }
        try #require(app.buttons["OK"].waitForExistence(timeout: 10))
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Opposite page, \(appearance)")
        let message = app.staticTexts["Your draft is ready."].firstMatch
        let contrast = try #require(message.screenshot().textContrast)
        #expect(contrast >= XCUIScreenshot.readableContrast)
        try app.performAccessibilityAuditAtAnyScale()
    }

    @Test(arguments: Appearance.allCases)
    func `A pending app return names the site and handler and Escape cancels`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-panels", "-uitest-external-callback"]
        app.launch()
        let open = app.buttons["Open app"]
        try #require(open.waitUntilReady(timeout: 10))
        #expect(app.staticTexts["Return to app?"].exists)
        #expect(app.staticTexts["Example (com.example.sample)"].exists)
        #expect(app.buttons["Cancel"].isHittable)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "App return, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        #expect(open.waitForNonExistence(timeout: 4))
        #expect(app.webViews.firstMatch.textViews.firstMatch.waitForExistence(timeout: 4))
    }

    @Test(arguments: Appearance.allCases)
    func `A website asking to open an app names it and a quick repeat is paused`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments += ["-uitest-panels", "-uitest-app-link"]
        app.launch()
        let open = app.buttons["openApp"]
        try #require(open.waitUntilReady(timeout: 10))
        #expect(app.staticTexts["Open “Notes Example”?"].exists)
        #expect(app.staticTexts["com.example.notes · EXAMPLE123"].exists)
        #expect(app.buttons["Cancel"].isHittable)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Open app, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        try #require(open.waitForNonExistence(timeout: 4))
        let review = app.buttons["reviewApp"]
        try #require(review.waitForExistence(timeout: 4))
        #expect(app.staticTexts["Request to open “Notes Example” paused"].exists)
        Attachment.record(app.windows.firstMatch.screenshot().image, named: "Paused app, \(appearance)")
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.escape, modifierFlags: [])
        #expect(review.waitForNonExistence(timeout: 4))
        #expect(app.webViews.firstMatch.textViews.firstMatch.waitForExistence(timeout: 4))
    }

    @Test(arguments: Appearance.allCases)
    func `A failed page stops announcing that it is opening`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-page-failure")
        app.launch()
        let message = "Well, that’s a blot."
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
        try app.performAccessibilityAuditAtAnyScale()
        retry.click()
        try #require(app.webViews.firstMatch.staticTexts["Flight feathers"].waitForExistence(timeout: 8))
        #expect(!failure.exists)
        #expect(!retry.exists)
        #expect(app.windows.count == 1)
        try app.performAccessibilityAuditAtAnyScale()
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
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey("w", modifierFlags: .command)
        #expect(window.waitForNonExistence(timeout: 5))
    }

    @Test(arguments: Appearance.allCases, [false, true])
    func `First host stays inside the field before and after commit`(appearance: Appearance, committed: Bool) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append(committed ? "-uitest-loading-address" : "-uitest-opening-address")
        app.launch()
        defer { app.terminate() }
        let field = app.textFields["address"]
        let host = app.staticTexts.matching(NSPredicate(format: "value == %@", "birds.example"))
        let stop = app.buttons["Stop"]
        try #require(field.waitForExistence(timeout: 5))
        try #require(stop.waitForExistence(timeout: 5))
        try #require(host.firstMatch.waitForExistence(timeout: 5))
        #expect(host.count == 1)
        let bounds = field.frame
        let site = host.firstMatch.frame
        #expect(bounds.contains(CGPoint(x: site.midX, y: site.midY)))
        #expect(site.maxX <= stop.frame.minX)
        if !committed { #expect(!app.buttons["siteInfo"].exists) }
        #expect(!app.buttons["sharePage"].exists)
    }

    /// A slow page never keeps its address from being read, copied or replaced.
    @Test(arguments: Appearance.allCases)
    func `An address can be edited while its page is still opening`(appearance: Appearance) throws {
        let app = XCUIApplication.freshPlume(in: appearance)
        app.launchArguments.append("-uitest-opening-address")
        app.launch()
        defer { app.terminate() }
        let field = app.textFields["address"]
        let host = app.staticTexts.matching(NSPredicate(format: "value == %@", "birds.example")).firstMatch
        try #require(host.waitForExistence(timeout: 8))
        func showsWholeAddress() -> Bool {
            let deadline = ContinuousClock.now + .seconds(4)
            while field.value as? String != "https://birds.example", .now < deadline {
                Thread.sleep(forTimeInterval: 0.1)
            }
            return field.value as? String == "https://birds.example"
        }
        for shortcut in [false, true] {
            if shortcut { app.typeKey("l", modifierFlags: .command) } else { field.click() }
            try #require(showsWholeAddress())
            #expect(!app.buttons["siteInfo"].exists)
            #expect(!app.buttons["Back"].isEnabled && !app.buttons["Forward"].isEnabled)
            Attachment.record(app.windows.firstMatch.screenshot().image, named: "Opening address, \(appearance)")
            // The whole address starts selected, so typing replaces it.
            field.typeText("x")
            #expect(field.value as? String == "x")
            field.typeKey(.escape, modifierFlags: [])
            try #require(host.waitForExistence(timeout: 4))
        }
        try app.performAccessibilityAuditAtAnyScale()
        app.menuBars.menuBarItems["View"].click()
        app.menuItems["Show Icons Only"].firstMatch.click()
        let tile = app.buttons["railAddress"]
        try #require(tile.waitForExistence(timeout: 4))
        tile.click()
        #expect(field.waitForExistence(timeout: 4))
        #expect(showsWholeAddress())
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
        field.click()
        try #require(field.value as? String == "https://two.example")
        field.typeText("replacement.example")
        #expect(field.value as? String == "replacement.example")
        field.typeKey(.escape, modifierFlags: [])
        try #require(shows("two.example"))
        let picture = app.windows.firstMatch.screenshot()
        Attachment.record(picture.image, named: "Navigation, \(appearance)")
        #expect(appearance.matches(picture))
        try #require(shows("Not secure"))
        try app.performAccessibilityAuditAtAnyScale()
        app.typeKey(.leftArrow, modifierFlags: [.option, .command])
        try #require(shows("one.example"))
        app.typeKey(.rightArrow, modifierFlags: [.option, .command])
        try #require(shows("two.example"))
        app.typeKey("r", modifierFlags: .command)
        #expect(shows("Saved page 2 reloads 1"))
    }
}
