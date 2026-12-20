import SwiftUI

/// Fills the whole window with a single surface option for isolated GPU measurement.
struct SingleSurfaceBenchmarkView: View {
    let target: SurfacesModel.BenchmarkTarget
    let isDark: Bool
    let showPageTint: Bool
    let reduceTransparency: Bool

    var body: some View {
        switch target {
        case .sidebar(let option):
            SidebarSurface(
                option: option, isDark: isDark, showPageTint: showPageTint, reduceTransparency: reduceTransparency,
                cornerRadius: 0
            ) { Color.clear }
            .ignoresSafeArea()
        case .startPage(let option):
            StartPageSurface(
                option: option, isDark: isDark, reduceTransparency: reduceTransparency, cornerRadius: 0
            ) { Color.clear }
            .ignoresSafeArea()
        }
    }
}
