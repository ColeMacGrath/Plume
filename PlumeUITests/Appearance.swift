import XCUIAutomation

/// Light or dark, so a UI test can open the app in each without changing the Mac's own setting.
enum Appearance: CaseIterable {
    /// Dark text on a light window.
    case light
    /// Light text on a dark window.
    case dark

    /// The launch arguments that open Plume Debug in this appearance, whatever the Mac is set to.
    var launchArguments: [String] { ["-uitest-appearance", "\(self)"] }

    /// Returns whether a picture has the expected background brightness.
    ///
    /// It proves that the launch arguments still work. Without it, a dark test could quietly look at a light window.
    ///
    /// - Parameters:
    ///   - screenshot: A picture of the window or a native control.
    ///   - sampleLeadingPadding: Checks the left inset for controls whose center can contain text.
    /// - Returns: `true` when the middle is dark in ``dark`` or light in ``light``.
    @MainActor func matches(_ screenshot: XCUIScreenshot, sampleLeadingPadding: Bool = false) -> Bool {
        matches(screenshot, across: sampleLeadingPadding ? 0.025 : 0.5)
    }

    /// Returns whether one spot halfway down a picture has the expected brightness.
    ///
    /// - Parameters:
    ///   - screenshot: A picture of the window or a native control.
    ///   - across: How far from the left edge the spot is, from 0 to 1. Choose one without text.
    /// - Returns: `true` when the spot is dark in ``dark`` or light in ``light``.
    @MainActor func matches(_ screenshot: XCUIScreenshot, across: Double) -> Bool {
        guard let picture = screenshot.pixels else { return false }
        let sample = picture[Int(Double(picture.width) * across), picture.height / 2]
        return (max(sample.red, sample.green, sample.blue) < 0.5) == (self == .dark)
    }
}
