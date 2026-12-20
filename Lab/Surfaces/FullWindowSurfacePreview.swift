import SwiftUI

/// Shows one sidebar option paired with the start page or website at Plume's real 248 pt sidebar width.
struct FullWindowSurfacePreview: View {
    let sidebarOption: SidebarSurfaceOption
    let startPageOption: StartPageSurfaceOption
    let content: FullWindowContent
    let isDark: Bool
    let showPageTint: Bool
    let reduceTransparency: Bool

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 0) {
                SidebarSampleView(
                    option: sidebarOption,
                    isDark: isDark,
                    showPageTint: showPageTint && content == .website,
                    hasActiveWebsite: content == .website,
                    reduceTransparency: reduceTransparency,
                    cornerRadius: 0,
                    showCaption: false,
                    showWindowDots: false
                )
                .frame(width: 248)
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(SurfacePalette.thinLine(dark: isDark))
                        .frame(width: 1)
                }

                switch content {
                case .startPage:
                    StartPageSampleView(
                        option: startPageOption,
                        isDark: isDark,
                        reduceTransparency: reduceTransparency,
                        compact: false,
                        cornerRadius: 0)
                case .website:
                    ArticleSamplePane(isDark: isDark)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
