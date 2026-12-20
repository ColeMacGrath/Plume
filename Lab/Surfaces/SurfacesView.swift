import SwiftUI

/// Compares materials for the smoked-glass sidebar and clear start page.
///
/// Launch arguments:
/// - `-lab-surface-mode sidebar|startPage|fullWindow`
/// - `-lab-backdrop desktop|busy|bright|dark`
/// - `-lab-sidebar <SidebarSurfaceOption>`
/// - `-lab-startpage <StartPageSurfaceOption>`
/// - `-lab-full-content startPage|website`
/// - `-lab-page-tint YES|NO`
/// - `-lab-readable-tint YES|NO`
/// - `-lab-reduce-transparency YES|NO`
/// - `-lab-surface-bench sidebar:<option>|start:<option>` (isolated single-surface window for GPU measurement)
struct SurfacesView: View {
    @State private var model = SurfacesModel()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        Group {
            if let target = model.benchmarkTarget {
                SingleSurfaceBenchmarkView(
                    target: target,
                    isDark: isDark,
                    showPageTint: model.showPageTint,
                    reduceTransparency: model.reduceTransparency)
            } else {
                VStack(spacing: 0) {
                    SurfacesControlBar(model: model, isDark: isDark)
                    SurfacesContentArea(
                        mode: model.mode,
                        selectedSidebar: model.selectedSidebar,
                        selectedStartPage: model.selectedStartPage,
                        fullWindowContent: model.fullWindowContent,
                        isDark: isDark,
                        showPageTint: model.showPageTint,
                        reduceTransparency: model.reduceTransparency)
                }
            }
        }
        .environment(\.usesReadableTint, model.usesReadableTint)
        .background {
            WindowTransparencyBridge(
                backdrop: model.backdrop,
                isDark: isDark,
                reduceTransparency: model.reduceTransparency)
        }
        .onChange(of: systemReduceTransparency, initial: true) {
            model.syncSystemReduceTransparency(systemReduceTransparency)
        }
        .ignoresSafeArea()
    }
}

#Preview("Sidebar options (dark)", traits: .fixedLayout(width: 1580, height: 816)) {
    SurfacesView().preferredColorScheme(.dark)
}

#Preview("Sidebar options (light)", traits: .fixedLayout(width: 1580, height: 816)) {
    SurfacesView().preferredColorScheme(.light)
}
