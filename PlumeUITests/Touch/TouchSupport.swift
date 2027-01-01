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
    ///   - appearance: Light or dark, whatever the device is set to. Private browsing is always dark.
    ///   - options: More launch arguments.
    /// - Returns: The running app, with its bar on screen.
    /// - Throws: A failed requirement when the bar or the last site doesn’t appear.
    @MainActor static func touchPlume(
        _ sites: [String] = [], page: String? = nil, appearance: Appearance = .light, options: [String] = []
    ) throws -> XCUIApplication {
        let app = startTouch(sites, page: page, appearance: appearance, options: options)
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
    ///   - appearance: Light or dark, whatever the device is set to. Private browsing is always dark.
    ///   - options: More launch arguments.
    /// - Returns: The app.
    @MainActor static func startTouch(
        _ sites: [String] = [], page: String? = nil, appearance: Appearance = .light, options: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        // Xcode reads an argument like a shell: it cuts at a line break and drops quotes.
        let page = page?.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        app.launchArguments = ["-uitest-article", "YES"] + appearance.launchArguments + options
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

    /// A tab or a pinned site in the sidebar, by the name it shows.
    ///
    /// - Parameter name: The title of the page or the name of the pin.
    /// - Returns: The row, whether or not it exists.
    @MainActor func sidebarRow(_ name: String) -> XCUIElement {
        buttons.matching(
            NSPredicate(
                format: "identifier BEGINSWITH 'tab-' AND (label ENDSWITH %@ OR label CONTAINS %@)", ", \(name)",
                ", \(name),")
        ).firstMatch
    }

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
    ///   - unsure: Gets the text that may not grow or may be cut off, instead of an issue. The audit
    ///     makes all text larger, so the last lines of a list leave the screen before it can compare them.
    /// - Throws: When the audit can’t run. Each problem is recorded as an issue.
    @MainActor func auditTouchScreen(
        bar: [String] = [], for types: XCUIAccessibilityAuditType = .all,
        unsure: ((TextSample) -> Void)? = nil
    ) throws {
        // While the audit asks, the text can already be larger, so its ordinary size comes first.
        var sizes: [String: CGSize] = [:]
        if unsure != nil {
            let bounds = windows.firstMatch.frame
            // A website can take its own words away for a moment.
            for text in staticTexts.allElementsBoundByIndex where text.exists {
                // Offscreen rows can have no activation point on the open Duo.
                let frame = text.frame
                guard !frame.isEmpty, frame.intersects(bounds), text.isHittable, text.label.count > 1 else { continue }
                sizes[text.label] = sizes[text.label] ?? frame.size
            }
        }
        try performAccessibilityAuditAtAnyScale(for: types) { issue in
            guard let element = issue.element else {
                // Without a name, check every visible label at the largest text size.
                guard [.dynamicType, .textClipped].contains(issue.auditType), let unsure, !sizes.isEmpty else {
                    return false
                }
                for (label, size) in sizes {
                    unsure(
                        TextSample(
                            label: label, type: .staticText, height: size.height,
                            isCutOff: issue.auditType == .textClipped))
                }
                return true
            }
            // The website inside isn’t part of Plume.
            if webViews.firstMatch.exists,
                webViews.descendants(matching: element.elementType).named(element.label).exists,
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
            if issue.auditType == .dynamicType, navigationBars.buttons.named(element.label).exists { return true }
            if [.dynamicType, .textClipped].contains(issue.auditType), let unsure, element.label.count > 1 {
                let height = (sizes[element.label] ?? element.frame.size).height
                unsure(
                    TextSample(
                        label: element.label, type: element.elementType, height: height,
                        isCutOff: issue.auditType == .textClipped))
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

    /// Waits for something that has to follow a tap, and keeps what was on screen when it doesn’t.
    ///
    /// The pages of these tests are made up, so the picture and the list of elements hold nothing private.
    ///
    /// - Parameters:
    ///   - element: What has to appear.
    ///   - name: Its name in the report.
    /// - Throws: A failed requirement after five seconds.
    @MainActor func require(_ element: XCUIElement, _ name: String) throws {
        if element.waitForExistence(timeout: 5) { return }
        Attachment.record(screenshot().pngRepresentation, named: "Without \(name).png")
        Attachment.record(debugDescription, named: "Without \(name).txt")
        // A card that is there now came late. One that never comes was never asked for, or can’t be found.
        try #require(element.exists, "\(name) did not appear within five seconds.")
        Issue.record("\(name) appeared only after five seconds.")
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
    ///   - stay: How long it rests before it leaves. Zero keeps its speed, as in a push.
    @MainActor func drag(
        from start: CGPoint, to end: CGPoint, hold: TimeInterval = 0.05, velocity: XCUIGestureVelocity = .default,
        stay: TimeInterval = 0.2
    ) {
        let corner = windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        corner.withOffset(CGVector(dx: start.x, dy: start.y)).press(
            forDuration: hold, thenDragTo: corner.withOffset(CGVector(dx: end.x, dy: end.y)), withVelocity: velocity,
            thenHoldForDuration: stay)
    }
}

/// One piece of text at the ordinary text size, to find it again at another one.
struct TextSample: Hashable {
    /// Its words.
    let label: String
    /// What it is, because a row can repeat the words of its text.
    let type: XCUIElement.ElementType
    /// Its height in points.
    let height: CGFloat
    /// Whether the audit found words cut off, instead of text that keeps its size.
    ///
    /// Text can grow and still lose its last words, so growing never answers this one.
    let isCutOff: Bool

    /// Whether what was read from a picture holds all of a text, in order and as often as it says each word.
    ///
    /// Lines, hyphens, punctuation and accents don’t count, because reading a picture gets them wrong.
    ///
    /// - Parameters:
    ///   - picture: What was read.
    ///   - text: The whole text.
    /// - Returns: False as soon as one word is missing, also at the end.
    nonisolated static func reads(_ picture: String, all text: String) -> Bool {
        func letters(_ words: String) -> String {
            words.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter {
                $0.isLetter || $0.isNumber
            }
        }
        let wanted = letters(text)
        return !wanted.isEmpty && letters(picture).contains(wanted)
    }
}

extension XCUIElement {
    /// Whether a picture of the element shows every word of its label.
    @MainActor var showsWholeLabel: Bool { TextSample.reads(wordsInPicture, all: label) }

    /// Whether a picture of the element shows the last four words of its label.
    @MainActor var showsEndOfLabel: Bool {
        TextSample.reads(wordsInPicture, all: label.split(separator: " ").suffix(4).joined(separator: " "))
    }

    @MainActor private var wordsInPicture: String {
        guard let image = screenshot().image.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { return "" }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }
}

extension XCUIElementQuery {
    /// The first element with this label, however long it is.
    ///
    /// A subscript ends the whole test run for a name over 128 characters.
    ///
    /// - Parameter label: The whole label.
    /// - Returns: The element, whether or not it exists.
    @MainActor func named(_ label: String) -> XCUIElement {
        matching(NSPredicate(format: "label == %@", label)).firstMatch
    }
}
