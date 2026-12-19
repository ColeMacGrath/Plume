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
}
