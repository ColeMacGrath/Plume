import AppKit
import SwiftUI

/// Draws the background for sidebar options other than Liquid Glass, which ``SidebarSurface`` applies to the content itself.
struct SidebarSurfaceBackground: View {
    /// Which public API option to render.
    let option: SidebarSurfaceOption
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether to apply the `#1F7F86` page-color tint.
    let showPageTint: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool
    /// Corner radius in points.
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            if reduceTransparency {
                SurfacePalette.solidSidebar(dark: isDark)
                if showPageTint { SurfacePalette.pageTint(dark: isDark) }
            } else {
                switch option {
                case .hudWindow:
                    VisualEffectBackdrop(material: .hudWindow)
                    SurfacePalette.sidebarTint(dark: isDark)
                    if showPageTint { SurfacePalette.pageTint(dark: isDark) }
                case .sidebar:
                    VisualEffectBackdrop(material: .sidebar)
                    SurfacePalette.sidebarTint(dark: isDark)
                    if showPageTint { SurfacePalette.pageTint(dark: isDark) }
                case .underWindow:
                    VisualEffectBackdrop(material: .underWindowBackground)
                    SurfacePalette.sidebarTint(dark: isDark)
                    if showPageTint { SurfacePalette.pageTint(dark: isDark) }
                case .appKitGlass, .swiftUIGlass:
                    Color.clear
                case .swiftUIMaterial:
                    Rectangle().fill(.regularMaterial)
                    SurfacePalette.sidebarTint(dark: isDark)
                    if showPageTint { SurfacePalette.pageTint(dark: isDark) }
                }
            }
        }
        .clipShape(.rect(cornerRadius: cornerRadius))
    }
}
