import AppKit
import SwiftUI

/// Puts content on one of the sidebar options.
///
/// Both kinds of Liquid Glass hold their content. The others lie behind it.
struct SidebarSurface<Content: View>: View {
    /// Which public API option to render.
    let option: SidebarSurfaceOption
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether to apply the page-color tint.
    let showPageTint: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool
    /// Corner radius in points.
    let cornerRadius: CGFloat
    /// What lies on the surface.
    @ViewBuilder let content: Content

    var body: some View {
        if option == .appKitGlass && !reduceTransparency {
            AppKitGlassSurface(
                style: .regular, tintColor: SurfacePalette.sidebarNSTint(dark: isDark, showPageTint: showPageTint),
                cornerRadius: cornerRadius
            ) { content }
        } else {
            content
                .background {
                    SidebarSurfaceBackground(
                        option: option, isDark: isDark, showPageTint: showPageTint,
                        reduceTransparency: reduceTransparency, cornerRadius: cornerRadius)
                }
                .glassEffect(
                    !reduceTransparency && option == .swiftUIGlass
                        ? .regular.tint(SurfacePalette.sidebarGlassTint(dark: isDark, showPageTint: showPageTint))
                        : .identity,
                    in: .rect(cornerRadius: cornerRadius))
        }
    }
}
