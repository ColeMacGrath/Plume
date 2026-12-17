import AppKit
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
        guard let picture = NSBitmapImageRep(data: screenshot.pngRepresentation),
            let sample = picture.colorAt(
                x: picture.pixelsWide / (sampleLeadingPadding ? 40 : 2), y: picture.pixelsHigh / 2
            )?.usingColorSpace(.sRGB)
        else { return false }
        return (sample.brightnessComponent < 0.5) == (self == .dark)
    }
}
