import AppKit
import SwiftUI

/// Renders one of the three test wallpapers (busy, very bright, very dark) or stays clear for the real desktop.
struct SurfaceWallpaperView: View {
    /// Which backdrop to show.
    let backdrop: SurfaceBackdrop
    /// Whether the window is in dark mode.
    let isDark: Bool

    var body: some View {
        switch backdrop {
        case .desktop:
            Color.clear
        case .busy:
            BusyWallpaper(isDark: isDark)
        case .bright:
            BrightWallpaper()
        case .dark:
            DarkWallpaper()
        }
    }
}
