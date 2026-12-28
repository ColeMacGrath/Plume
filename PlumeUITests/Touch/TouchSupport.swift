import Foundation
import Testing
import Vision
import XCUIAutomation

/// Ends Plume in the test that started it, also when the test fails.
///
/// When the next test ends the old copy instead, the runner looks for its crash report for about twenty seconds. The news
/// that it ended then counts against the new copy, although that one runs, and every later wait fails at once.
struct EndsPlume: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void
    ) async throws {
        let result: Result<Void, any Error>
        do { result = .success(try await function()) } catch { result = .failure(error) }
        await MainActor.run { XCUIApplication().terminate() }
        try result.get()
    }
}

extension Trait where Self == EndsPlume {
    /// Ends Plume after each test of a suite.
    static var endsPlume: Self { EndsPlume() }
}

/// What the tests of the touch interface share. They run on iPhone, iPhone Duo and iPad.
extension XCUIApplication {
    /// Starts Plume with offline pages, as a new installation without any saved choice.
    ///
    /// - Parameters:
    ///   - sites: The addresses to open, in this order. The last one is on screen.
    ///   - page: The HTML that every address shows, or nil for Plume’s own article.
    ///   - options: More launch arguments.
    /// - Returns: The running app, with its bar on screen.
    /// - Throws: A failed requirement when the bar or the last site doesn’t appear.
    @MainActor static func touchPlume(
        _ sites: [String] = [], page: String? = nil, options: [String] = []
    ) throws -> XCUIApplication {
        let app = startTouch(sites, page: page, options: options)
        try #require(app.tabsButton.waitForExistence(timeout: 15))
        if let last = sites.last { try #require(app.siteButton(last).waitForExistence(timeout: 10)) }
        return app
    }

    /// Launches Plume with offline pages, without waiting for its bar.
    ///
    /// The suite needs ``EndsPlume``, or the runner may lose the app of the test after it.
    ///
    /// - Parameters:
    ///   - sites: The addresses to open, in this order. The last one is on screen.
    ///   - page: The HTML that every address shows, or nil for Plume’s own article.
    ///   - options: More launch arguments.
    /// - Returns: The app.
    @MainActor static func startTouch(
        _ sites: [String] = [], page: String? = nil, options: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        // Xcode reads an argument like a shell: it cuts at a line break and drops quotes.
        let page = page?.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        app.launchArguments = ["-uitest-article", "YES"] + options
        if let page { app.launchArguments += ["-uitest-page", page] }
        for site in sites { app.launchArguments += ["-uitest-open", "https://\(site)/"] }
        app.launch()
        return app
    }

    /// The button with the number of tabs.
    @MainActor var tabsButton: XCUIElement { buttons["Tabs"] }

    /// The button that names the site on screen.
    ///
    /// - Parameter site: The host.
    /// - Returns: The button, whether or not it exists.
    @MainActor func siteButton(_ site: String) -> XCUIElement { buttons[site].firstMatch }

    /// How many tabs the bar counts.
    @MainActor var tabCount: Int? { (tabsButton.value as? String).flatMap(Int.init) }

    /// Waits until the bar counts this many tabs.
    ///
    /// - Parameter count: The expected number.
    /// - Returns: False after eight seconds.
    @MainActor func waitForTabs(_ count: Int) -> Bool {
        buttons.matching(NSPredicate(format: "label == 'Tabs' AND value == %@", String(count))).firstMatch
            .waitForExistence(timeout: 8)
    }

    /// Holds a button of the bar and chooses from the strip that stays open.
    ///
    /// - Parameters:
    ///   - title: The item.
    ///   - button: The button of the bar.
    /// - Throws: A failed requirement when the strip lacks the item.
    @MainActor func choose(_ title: String, from button: XCUIElement) throws {
        button.press(forDuration: 0.6)
        let item = buttons[title].firstMatch
        try #require(item.waitForExistence(timeout: 5), "The strip has no \(title)")
        item.tap()
    }

    /// Opens the card with everything that is used less often.
    ///
    /// - Parameter site: The site on screen.
    /// - Throws: A failed requirement when the card doesn’t open.
    @MainActor func openMore(over site: String) throws {
        try choose("More", from: siteButton(site))
        try #require(buttons["Downloads"].firstMatch.waitForExistence(timeout: 5))
    }

    /// Audits a screen of the touch interface.
    ///
    /// The round buttons and the address stop growing at the largest ordinary text size, like the system’s own bars. They
    /// would cover the page. A letter in place of an icon is a picture. Only those may keep their size, and only while the
    /// audit asks about text size. A button that can’t be used now is pale on purpose. Everything else counts.
    ///
    /// - Parameters:
    ///   - bar: The words on the round buttons right now.
    ///   - types: What to check.
    ///   - known: Text that the system draws in its own pale gray.
    ///   - unsure: Gets the name and size of text that may not grow or may be cut off, instead of an issue. The audit
    ///     makes all text larger, so the last lines of a list leave the screen before it can compare them.
    /// - Throws: When the audit can’t run. Each problem is recorded as an issue.
    @MainActor func auditTouchScreen(
        bar: [String] = [], for types: XCUIAccessibilityAuditType = .all, known: Set<String> = [],
        unsure: ((String, CGSize) -> Void)? = nil
    ) throws {
        // While the audit asks, the text can already be larger, so its ordinary size comes first.
        var sizes: [String: CGSize] = [:]
        if unsure != nil {
            let bounds = windows.firstMatch.frame
            for text in staticTexts.allElementsBoundByIndex {
                // Offscreen rows can have no activation point on the open Duo.
                let frame = text.frame
                guard !frame.isEmpty, frame.intersects(bounds), text.isHittable, text.label.count > 1 else { continue }
                sizes[text.label] = sizes[text.label] ?? frame.size
            }
        }
        try performAccessibilityAuditAtAnyScale(for: types, known: known) { issue in
            guard let element = issue.element else {
                // Without a name, check every visible label at the largest text size.
                guard [.dynamicType, .textClipped].contains(issue.auditType), let unsure, !sizes.isEmpty else {
                    return false
                }
                for (label, size) in sizes { unsure(label, size) }
                return true
            }
            // The website inside isn’t part of Plume.
            if webViews.firstMatch.exists, webViews.descendants(matching: element.elementType)[element.label].exists,
                webViews.firstMatch.frame.contains(element.frame)
            {
                return true
            }
            // A site is named by its address, also when that is no word.
            if issue.auditType == .sufficientElementDescription { return bar.contains(element.label) }
            // The edge of a sheet hides the next rows of its list. A picture would only show what lies behind.
            if issue.auditType == .contrast {
                return element.exists && (!element.isEnabled || !element.isHittable || isCut(element.frame))
            }
            // The system's own bar at the top keeps its size. Holding such a button shows it large.
            if issue.auditType == .dynamicType, navigationBars.buttons[element.label].exists { return true }
            if [.dynamicType, .textClipped].contains(issue.auditType), let unsure, element.label.count > 1 {
                unsure(element.label, sizes[element.label] ?? element.frame.size)
                return true
            }
            // The audit only guesses here. A picture shows whether the whole word is there.
            if issue.auditType == .textClipped, element.showsWholeLabel { return true }
            guard issue.auditType == .dynamicType || issue.auditType == .textClipped,
                element.elementType == .staticText
            else { return false }
            return element.label.count == 1 || bar.contains(element.label)
        }
    }

    /// The size of the window, in points.
    @MainActor var windowSize: CGSize { windows.firstMatch.frame.size }

    /// Drags a finger over the window.
    ///
    /// - Parameters:
    ///   - start: Where it comes down, in points.
    ///   - end: Where it leaves.
    ///   - hold: How long it waits before it moves, in seconds.
    ///   - velocity: How fast it goes.
    @MainActor func drag(
        from start: CGPoint, to end: CGPoint, hold: TimeInterval = 0.05, velocity: XCUIGestureVelocity = .default
    ) {
        let corner = windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        corner.withOffset(CGVector(dx: start.x, dy: start.y)).press(
            forDuration: hold, thenDragTo: corner.withOffset(CGVector(dx: end.x, dy: end.y)), withVelocity: velocity,
            thenHoldForDuration: 0.2)
    }
}

extension XCUIElement {
    /// Whether a picture of the element shows every word of its label.
    @MainActor var showsWholeLabel: Bool {
        guard let image = screenshot().image.cgImage else { return false }
        let request = VNRecognizeTextRequest()
        do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { return false }
        let read = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        // Three dots that belong to the label can be read as full stops.
        let words = label.replacing("…", with: "").split(separator: " ")
        return !words.isEmpty && words.allSatisfy { read.localizedCaseInsensitiveContains($0) }
    }
}
