import SwiftUI

/// Switches between the sidebar grid, start-page grid, and full-window preview.
struct SurfacesContentArea: View {
    let mode: SurfaceMode
    let selectedSidebar: SidebarSurfaceOption
    let selectedStartPage: StartPageSurfaceOption
    let fullWindowContent: FullWindowContent
    let isDark: Bool
    let showPageTint: Bool
    let reduceTransparency: Bool

    var body: some View {
        switch mode {
        case .sidebar:
            SidebarComparisonStrip(
                isDark: isDark,
                showPageTint: showPageTint,
                reduceTransparency: reduceTransparency)
        case .startPage:
            StartPageComparisonGrid(
                isDark: isDark,
                reduceTransparency: reduceTransparency)
        case .fullWindow:
            FullWindowSurfacePreview(
                sidebarOption: selectedSidebar,
                startPageOption: selectedStartPage,
                content: fullWindowContent,
                isDark: isDark,
                showPageTint: showPageTint,
                reduceTransparency: reduceTransparency)
        }
    }
}
