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

    /// Returns whether a picture of a window looks like this appearance, judged by the brightness of its middle.
    ///
    /// It proves that the launch arguments still work. Without it, a dark test could quietly look at a light window.
    ///
    /// - Parameter screenshot: A picture of a window whose middle is plain background.
    /// - Returns: `true` when the middle is dark in ``dark`` or light in ``light``.
    @MainActor func matches(_ screenshot: XCUIScreenshot) -> Bool {
        guard let picture = NSBitmapImageRep(data: screenshot.pngRepresentation),
            let middle = picture.colorAt(x: picture.pixelsWide / 2, y: picture.pixelsHigh / 2)?.usingColorSpace(.sRGB)
        else { return false }
        return (middle.brightnessComponent < 0.5) == (self == .dark)
    }
}
