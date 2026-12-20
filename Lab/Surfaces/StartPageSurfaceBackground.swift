import AppKit
import SwiftUI

/// Draws the background for start-page options other than Liquid Glass, which ``StartPageSurface`` applies to the content itself.
struct StartPageSurfaceBackground: View {
    /// Which public API option to render.
    let option: StartPageSurfaceOption
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool
    /// Corner radius in points.
    let cornerRadius: CGFloat

    @Environment(\.usesReadableTint) private var usesReadableTint

    var body: some View {
        ZStack {
            if reduceTransparency {
                SurfacePalette.solidStartPage(dark: isDark)
            } else {
                switch option {
                case .tintOnly:
                    SurfacePalette.startPageTint(dark: isDark, readable: usesReadableTint)
                case .underWindow:
                    VisualEffectBackdrop(material: .underWindowBackground)
                    SurfacePalette.startPageTint(dark: isDark, readable: usesReadableTint)
                case .fullScreenUI:
                    VisualEffectBackdrop(material: .fullScreenUI)
                    SurfacePalette.startPageTint(dark: isDark, readable: usesReadableTint)
                case .appKitGlassClear, .swiftUIGlassClear:
                    Color.clear
                case .swiftUIMaterial:
                    Rectangle().fill(.ultraThinMaterial)
                    SurfacePalette.startPageTint(dark: isDark, readable: usesReadableTint)
                }
            }
        }
        .clipShape(.rect(cornerRadius: cornerRadius))
    }
}
