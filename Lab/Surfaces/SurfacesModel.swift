import Observation
import SwiftUI

/// State for step 1.3: comparing smoked-glass sidebar and clear start-page options side by side.
@Observable
final class SurfacesModel {
    /// Whether a single surface fills the window cleanly for GPU benchmarking.
    enum BenchmarkTarget: Equatable {
        /// One sidebar option fills the window.
        case sidebar(SidebarSurfaceOption)
        /// One start-page option fills the window.
        case startPage(StartPageSurfaceOption)
    }

    /// Which comparison view is shown.
    var mode: SurfaceMode
    /// Which wallpaper or real desktop lies behind the surfaces.
    var backdrop: SurfaceBackdrop
    /// Chosen sidebar surface for the full-window preview.
    var selectedSidebar: SidebarSurfaceOption
    /// Chosen start-page surface for the full-window preview.
    var selectedStartPage: StartPageSurfaceOption
    /// Whether the full-window preview shows the start page or a sample website.
    var fullWindowContent: FullWindowContent
    /// Whether to apply the open page's teal color tint over the sidebar.
    var showPageTint: Bool
    /// Whether start pages use the stronger, readable tint instead of the approved one.
    var usesReadableTint: Bool
    /// Whether surfaces render opaque, synced with macOS's Reduce Transparency setting and toggleable for testing.
    var reduceTransparency: Bool
    /// Optional single-surface target set by launch arguments for isolated GPU measurement.
    let benchmarkTarget: BenchmarkTarget?

    private let hasReduceTransparencyOverride: Bool

    /// Creates the surfaces experiment state from optional launch arguments.
    init(options: UserDefaults = .standard) {
        mode = options.string(forKey: "lab-surface-mode").flatMap(SurfaceMode.init) ?? .sidebar
        backdrop = options.string(forKey: "lab-backdrop").flatMap(SurfaceBackdrop.init) ?? .busy
        selectedSidebar = options.string(forKey: "lab-sidebar").flatMap(SidebarSurfaceOption.init) ?? .hudWindow
        selectedStartPage =
            options.string(forKey: "lab-startpage").flatMap(StartPageSurfaceOption.init) ?? .appKitGlassClear
        fullWindowContent =
            options.string(forKey: "lab-full-content").flatMap(FullWindowContent.init) ?? .startPage
        showPageTint = options.object(forKey: "lab-page-tint") == nil ? true : options.bool(forKey: "lab-page-tint")
        usesReadableTint = options.bool(forKey: "lab-readable-tint")
        hasReduceTransparencyOverride = options.object(forKey: "lab-reduce-transparency") != nil
        reduceTransparency = options.bool(forKey: "lab-reduce-transparency")

        if let raw = options.string(forKey: "lab-surface-bench") {
            if raw.hasPrefix("sidebar:"), let option = SidebarSurfaceOption(rawValue: String(raw.dropFirst(8))) {
                benchmarkTarget = .sidebar(option)
            } else if raw.hasPrefix("start:"), let option = StartPageSurfaceOption(rawValue: String(raw.dropFirst(6))) {
                benchmarkTarget = .startPage(option)
            } else {
                benchmarkTarget = nil
            }
        } else {
            benchmarkTarget = nil
        }
    }

    /// Syncs Reduce Transparency with macOS unless a launch argument explicitly overrode it.
    func syncSystemReduceTransparency(_ enabled: Bool) {
        guard !hasReduceTransparencyOverride else { return }
        reduceTransparency = enabled
    }
}
