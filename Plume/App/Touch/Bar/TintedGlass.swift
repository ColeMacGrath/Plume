import SwiftUI

/// Liquid Glass whose color fades instead of jumping.
///
/// Glass that is close together is one piece to the system. A tint that jumps on one part made the parts beside it flash,
/// even in its color. A resolved color is animated like a size, so no part ever jumps.
@Animatable
struct TintedGlass: ViewModifier {
    /// The color in the glass.
    var tint: Color.Resolved
    /// The corners of the glass.
    var corner: CGFloat
    /// False leaves the place empty.
    @AnimatableIgnored var hasGlass: Bool
    /// The part of the bar.
    @AnimatableIgnored var part: BarPart

    func body(content: Content) -> some View {
        // A spring swings past its end. Without the limit, glass that lost its color would turn into another kind.
        var shade = tint
        shade.opacity = max(tint.opacity, 0) + part.shade
        let color = shade.opacity > 0 ? Color(shade) : nil
        return content.glassEffect(
            hasGlass ? .regular.tint(color) : .identity, in: .rect(cornerRadius: max(corner, 0)))
    }
}
