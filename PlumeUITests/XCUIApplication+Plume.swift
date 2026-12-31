import CoreGraphics
import Testing
import XCUIAutomation

#if os(macOS)
    import AppKit
#endif

#if os(macOS)
    /// Plume Debug in one appearance, which it proves with a picture after every launch.
    ///
    /// Without it, a test for dark could look at a light window and still count as both.
    private final class CheckedApplication: XCUIApplication {
        private let expected: Appearance

        init(in appearance: Appearance) {
            expected = appearance
            super.init()
        }

        override func launch() {
            super.launch()
            let window = windows.firstMatch
            guard window.waitForExistence(timeout: 10) else {
                Issue.record("No window appeared, so the appearance stays unknown.")
                return
            }
            // The outermost margin holds no text and no icon of a tab. The extension previews paint it in both
            // appearances, so there the empty right side of the centered card counts, whatever size the window has.
            let isCard = launchArguments.contains("-preview-extensions")
            let across = isCard ? 0.5 + 300 / window.frame.width : 0.004
            // The first frames can come before the page has its colors.
            let deadline = ContinuousClock.now + .seconds(5)
            while !expected.matches(window.screenshot(), across: across) {
                guard .now < deadline else {
                    Attachment.record(window.screenshot().image, named: "Expected \(expected)")
                    Issue.record("The window is not \(expected).")
                    return
                }
            }
        }
    }

    extension XCUIApplication {
        /// Looks for the selected tab’s enabled command, then closes the menu.
        ///
        /// - Parameters:
        ///   - title: The label appropriate to the current tab state.
        ///   - timeout: How long each menu lookup may wait, in seconds.
        /// - Returns: Whether the Tabs menu offers the command.
        func offersTabCommand(_ title: String, timeout: Double = 5) -> Bool {
            let menu = menuBars.menuBarItems["Tabs"]
            guard menu.waitForExistence(timeout: timeout) else { return false }
            menu.click()
            defer { typeKey(.escape, modifierFlags: []) }
            let item = menu.menuItems[title].firstMatch
            return item.waitForExistence(timeout: timeout) && item.isEnabled
        }

        /// Waits until the notice that Safe Browsing can't check a Chromium page has left by itself.
        ///
        /// Tests have no key for Google's service, so the notice lies over the top of the page for four seconds. A slow
        /// page can be ready after it has gone.
        ///
        /// - Throws: A failed requirement when the notice stays.
        @MainActor func waitForSafeBrowsingNotice() throws {
            let notice = buttons["Dismiss"].firstMatch
            guard notice.waitForExistence(timeout: 2) else { return }
            try #require(notice.waitForNonExistence(timeout: 10))
        }

        /// Shows the offline article in the private window in front, and waits until it is complete.
        ///
        /// Some fixtures open the window with the article already there. Otherwise its address is entered.
        ///
        /// - Throws: A failed requirement when the page doesn’t appear.
        @MainActor func openPrivatePage() throws {
            let window = windows.containing(.any, identifier: "privateWindow").firstMatch
            let article = window.webViews.staticTexts["Winter in the tide pools"].firstMatch
            let field = window.textFields["startSearch"]
            if field.waitForExistence(timeout: 3) {
                typeKey("l", modifierFlags: .command)
                field.enter("tidewater.example")
                typeKey(.return, modifierFlags: [])
            }
            try #require(article.waitForExistence(timeout: 10))
        }

        /// Opens the overview from the menu.
        ///
        /// Its shortcut is ⇧⌘\\ on a US keyboard. macOS moves it to another key on others, such as ⇧⌘¿ in Latin America.
        func showAllTabs() {
            let menu = menuBars.menuBarItems["Tabs"]
            menu.click()
            menu.menuItems["All tabs"].firstMatch.click()
        }

        /// Checks a full site name without sending it to the runner as a query identifier.
        ///
        /// - Parameter site: The complete expected authority.
        /// - Returns: Whether a static text element exposes the exact name.
        func displaysAuthority(_ site: String) -> Bool {
            staticTexts.allElementsBoundByIndex.contains { $0.label == site || ($0.value as? String) == site }
        }

        /// Creates Plume Debug, ready to launch without the windows of an earlier run.
        ///
        /// Every UI test starts from here. Xcode 27.3 only connects the test runner to the window system when it records the
        /// screen, and Plume turns that off because other windows are private. Without a connection, the first click or
        /// picture stops the runner with `CGS_REQUIRE_INIT`. Asking for the main display connects it. When the tests pass
        /// without that line, it can go.
        ///
        /// - Parameters:
        ///   - appearance: Light or dark, or `nil` to follow the Mac.
        ///   - article: Open the original offline document for document and tab fixtures.
        /// - Returns: The app, not launched yet.
        static func freshPlume(in appearance: Appearance? = nil, article: Bool = true) -> XCUIApplication {
            _ = CGMainDisplayID()
            let app = appearance.map { CheckedApplication(in: $0) } ?? XCUIApplication()
            app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"] + (appearance?.launchArguments ?? [])
            // Pair the fixture switch with a value so subsequent launch preferences keep their own arguments.
            app.launchArguments += [article ? "-uitest-article" : "-uitest-native", "YES"]
            return app
        }

        /// Sizes an offline article with a real window drag and returns a closure to restore its previous size.
        ///
        /// A prior test can leave a small window behind. The sidebar or popover then covers
        /// the article text whose contrast the system samples from the screen.
        ///
        /// - Parameter narrow: Whether to exercise the minimum window instead of the design size.
        /// - Returns: The cleanup action for this window.
        /// - Throws: When the window does not appear.
        @MainActor func sizeDocumentForAudit(narrow: Bool = false) throws -> @MainActor () -> Void {
            let window = windows.firstMatch
            try #require(window.waitForExistence(timeout: 8))
            let initial = window.frame.size
            func resize(to size: CGSize) {
                let actual = window.frame.size
                let delta = CGVector(dx: size.width - actual.width, dy: size.height - actual.height)
                guard abs(delta.dx) > 2 || abs(delta.dy) > 2 else { return }
                let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
                    .withOffset(CGVector(dx: -2, dy: -2))
                corner.click(forDuration: 0.2, thenDragTo: corner.withOffset(delta))
            }
            let target = narrow ? CGSize(width: 760, height: 480) : CGSize(width: 1320, height: 816)
            resize(to: narrow ? CGSize(width: target.width - 40, height: target.height - 40) : target)
            if narrow {
                #expect(window.frame.width <= target.width + 8)
                // The frame includes the system title area. Verify the actual lower limit
                // by attempting to shrink past it without assuming a title bar height.
                let minimum = window.frame.size
                resize(to: CGSize(width: target.width - 80, height: target.height - 80))
                #expect(window.frame.size == minimum)
            }
            return {
                if window.exists { resize(to: initial) }
            }
        }

        /// Moves an auxiliary window to the right so the article behind it remains readable during the audit.
        ///
        /// The audit examines both windows but takes the contrast sample from the frontmost pixels.
        @MainActor func separateWindowsForAudit() {
            guard windows.count == 2 else { return }
            let front = windows.element(boundBy: 0)
            let back = windows.element(boundBy: 1)
            let source = front.frame
            let target = back.frame
            guard let screen = NSScreen.main, screen.frame.contains(CGPoint(x: source.midX, y: screen.frame.midY))
            else {
                return
            }
            let right = screen.visibleFrame.maxX - source.width - 12
            let destination = min(target.maxX + 12, right)
            guard destination > target.midX, abs(destination - source.minX) > 1 else { return }
            let handle = front.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                .withOffset(CGVector(dx: 0, dy: 6))
            let move = CGVector(dx: destination - source.minX, dy: 0)
            handle.click(forDuration: 0.2, thenDragTo: handle.withOffset(move))
            front.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.96)).hover()
        }

    }
#endif

extension XCUIApplication {
    /// Returns whether an accessibility finding is only about the container SwiftUI puts around everything in a window.
    ///
    /// Every SwiftUI window on the Mac has that group, as large as the window itself and without a name. Plume can't
    /// name it, and VoiceOver reads what is inside. The audit reports it on every screen, seen with macOS 27.3. A
    /// popover and its own group have no name either. Anything smaller, or with another problem, still counts. Try
    /// without this after each macOS update: when the audit passes, the system has named them and this can go.
    ///
    /// - Parameter issue: A finding from `performAccessibilityAudit(for:_:)`.
    /// - Returns: `true` when the finding can be ignored.
    func isSystemContainer(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        guard issue.auditType == .sufficientElementDescription, let element = issue.element else { return false }
        // SwiftUI has no way to name the popover itself, or the tooltip that macOS shows where the pointer rests.
        if [.popover, .helpTag].contains(element.elementType) { return true }
        return element.elementType == .group
            && (windows.allElementsBoundByIndex + popovers.allElementsBoundByIndex).contains {
                $0.frame == element.frame
            }
    }
}

#if os(macOS)
    extension XCUIApplication {
        /// Returns whether a contrast or action finding is about an element that a scroll view's edge cuts off.
        ///
        /// The audit samples screen pixels and acts on screen points, so content that a scroll view leaves partly
        /// or wholly out of view reports contrast and action failures that a person can't meet there. Audit such an
        /// element again after scrolling it into view. Elements outside the scroll view are never excused.
        ///
        /// - Parameters:
        ///   - issue: A finding from `performAccessibilityAudit`.
        ///   - scroll: The scroll view that owns the content.
        /// - Returns: True only for contrast and action findings on the scroll view's content outside its visible frame.
        func isClipped(_ issue: XCUIAccessibilityAuditIssue, in scroll: XCUIElement) -> Bool {
            guard [.contrast, .action].contains(issue.auditType), let element = issue.element,
                !scroll.frame.contains(element.frame)
            else { return false }
            return scroll.descendants(matching: element.elementType).allElementsBoundByIndex.contains {
                $0.frame == element.frame
            }
        }
    }
#endif

extension XCUIElement {
    /// Types text, pressing the space and colon keys themselves.
    ///
    /// `typeText(_:)` can drop both on some keyboard layouts, such as Latin American. Check the field’s value after it.
    ///
    /// - Parameter text: What to type into the element that has the keyboard.
    func enter(_ text: String) {
        var part = ""
        for character in text {
            guard character == " " || character == ":" else {
                part.append(character)
                continue
            }
            if !part.isEmpty { typeText(part) }
            part = ""
            typeKey(character == " " ? XCUIKeyboardKey.space.rawValue : ":", modifierFlags: [])
        }
        if !part.isEmpty { typeText(part) }
    }

    /// Waits for a button that agrees to a question, which stays off during the question’s first half second.
    ///
    /// - Parameter timeout: How long to wait for each step, in seconds.
    /// - Returns: Whether the button exists and works.
    func waitUntilReady(timeout: Double = 5) -> Bool {
        waitForExistence(timeout: timeout) && wait(for: \.isEnabled, toEqual: true, timeout: timeout)
    }
}
