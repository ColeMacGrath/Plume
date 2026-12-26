import SwiftUI

/// Puts the picture of the old page where that page stood.
struct CoverPlace: ViewModifier {
    /// Where it stood.
    let rect: CGRect
    /// Whether the page is one of two.
    let isHalf: Bool

    func body(content: Content) -> some View {
        content
            .frame(width: rect.width, height: rect.height)
            .clipShape(.rect(cornerRadius: isHalf ? 16 : 0, style: .continuous))
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
