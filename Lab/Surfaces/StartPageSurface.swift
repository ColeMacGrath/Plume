import AppKit
import SwiftUI

/// Puts content on one of the start page options.
///
/// Both kinds of Liquid Glass hold their content. The others lie behind it.
struct StartPageSurface<Content: View>: View {
    /// Which public API option to render.
    let option: StartPageSurfaceOption
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool
    /// Corner radius in points.
    let cornerRadius: CGFloat
    /// What lies on the surface.
    @ViewBuilder let content: Content

    @Environment(\.usesReadableTint) private var usesReadableTint

    var body: some View {
        if option == .appKitGlassClear && !reduceTransparency {
            AppKitGlassSurface(
                style: .clear, tintColor: SurfacePalette.startPageNSTint(dark: isDark, readable: usesReadableTint),
                cornerRadius: cornerRadius
            ) { content }
        } else {
            content
                .background {
                    StartPageSurfaceBackground(
                        option: option, isDark: isDark, reduceTransparency: reduceTransparency,
                        cornerRadius: cornerRadius)
                }
                .glassEffect(
                    !reduceTransparency && option == .swiftUIGlassClear
                        ? .clear.tint(SurfacePalette.startPageTint(dark: isDark, readable: usesReadableTint))
                        : .identity,
                    in: .rect(cornerRadius: cornerRadius))
        }
    }
}
