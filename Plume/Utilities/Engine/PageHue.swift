// plume-allow: WebKit gives a page’s color as a UIColor on iPhone and iPad.
import SwiftUI

/// An opaque sRGB sample supplied by a document, kept only until its replacement.
nonisolated struct PageHue: Equatable, Sendable {
    /// The red component.
    let red: Double
    /// The green component.
    let green: Double
    /// The blue component.
    let blue: Double

    /// Creates an in-gamut sample, rejecting extended, nonfinite and translucent input.
    ///
    /// - Parameters:
    ///   - red: Encoded sRGB red.
    ///   - green: Encoded sRGB green.
    ///   - blue: Encoded sRGB blue.
    ///   - alpha: The declared opacity.
    init?(red: Double, green: Double, blue: Double, alpha: Double) {
        guard alpha == 1, (0...1).contains(red), (0...1).contains(green), (0...1).contains(blue) else { return nil }
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Reads the color that a page declared for its surroundings.
    ///
    /// - Parameter color: The engine’s color, in any color space.
    #if os(macOS)
        init?(_ color: NSColor) {
            guard let sample = color.usingColorSpace(.sRGB) else { return nil }
            self.init(
                red: sample.redComponent, green: sample.greenComponent, blue: sample.blueComponent,
                alpha: sample.alphaComponent)
        }
    #else
        init?(_ color: UIColor) {
            var red: CGFloat = 0
            var green: CGFloat = 0
            var blue: CGFloat = 0
            var alpha: CGFloat = 0
            guard unsafe color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
            self.init(red: red, green: green, blue: blue, alpha: alpha)
        }
    #endif
}
