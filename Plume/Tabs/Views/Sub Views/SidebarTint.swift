import SwiftUI

/// Adds a bounded page color to the sidebar without changing foreground styles.
struct SidebarTint: View {
    /// The visible page, absent on the start page.
    let decoration: PageDecoration?
    /// The same edge shape as the glass underneath.
    let shape: RoundedRectangle
    /// Whether motion effects are suppressed.
    let still: Bool
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let hue = decoration?.hue
        shape.fill(Self.color(hue, dark: theme.dark))
            .allowsHitTesting(false)
            .animation(still ? nil : .smooth(duration: Theme.slide), value: hue)
    }

    /// Keeps the site's hue while pulling all channels toward the current appearance.
    ///
    /// - Parameters:
    ///   - hue: An opaque, in-gamut sample, absent for a page with no theme.
    ///   - dark: Whether the glass carries light text.
    /// - Returns: A decorative wash, transparent when no color was supplied.
    static func color(_ hue: PageHue?, dark: Bool) -> Color {
        guard let hue else { return .clear }
        let span = 0.42
        let base = dark ? 0 : 1 - span
        return Color(
            .sRGB, red: base + span * hue.red, green: base + span * hue.green,
            blue: base + span * hue.blue, opacity: dark ? 0.22 : 0.15)
    }
}
