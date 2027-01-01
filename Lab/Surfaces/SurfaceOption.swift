import AppKit
import SwiftUI

/// The public macOS 26 options for Plume's smoked-glass sidebar surface.
enum SidebarSurfaceOption: String, CaseIterable, Identifiable, Equatable, Sendable {
    /// Visual effect view with the HUD window material and the Smoke tint.
    case hudWindow
    /// Visual effect view with the sidebar material and the Smoke tint.
    case sidebar
    /// Visual effect view with the under-window background material and the Smoke tint.
    case underWindow
    /// AppKit regular Liquid Glass tinted with Smoke.
    case appKitGlass
    /// SwiftUI regular Liquid Glass tinted with Smoke.
    case swiftUIGlass
    /// SwiftUI regular material plus the Smoke tint.
    case swiftUIMaterial

    var id: Self { self }

    /// Short plain label shown under each sample.
    var title: String {
        switch self {
        case .hudWindow: "HUD visual effect"
        case .sidebar: "Sidebar visual effect"
        case .underWindow: "Under-window effect"
        case .appKitGlass: "AppKit Liquid Glass"
        case .swiftUIGlass: "SwiftUI Liquid Glass"
        case .swiftUIMaterial: "SwiftUI Regular Material"
        }
    }

    /// The exact public API used by this option.
    var apiNote: String {
        switch self {
        case .hudWindow: "NSVisualEffectView (.hudWindow) + Smoke tint"
        case .sidebar: "NSVisualEffectView (.sidebar) + Smoke tint"
        case .underWindow: "NSVisualEffectView (.underWindowBackground) + Smoke tint"
        case .appKitGlass: "NSGlassEffectView (.regular) + tintColor"
        case .swiftUIGlass: "glassEffect(.regular.tint(...))"
        case .swiftUIMaterial: ".regularMaterial + Smoke tint"
        }
    }
}

/// The public macOS 26 options for Plume's see-through start page surface.
enum StartPageSurfaceOption: String, CaseIterable, Identifiable, Equatable, Sendable {
    /// Clear window with only the Smoke tint and no blur.
    case tintOnly
    /// Visual effect view with the under-window background material and the clear tint.
    case underWindow
    /// Visual effect view with the full-screen UI material, a light tint and a shade, as in Plume.
    case fullScreenUI
    /// AppKit clear Liquid Glass tinted with the start-page tint.
    case appKitGlassClear
    /// SwiftUI clear Liquid Glass tinted with the start-page tint.
    case swiftUIGlassClear
    /// SwiftUI ultra-thin material plus the clear tint.
    case swiftUIMaterial

    var id: Self { self }

    /// Short plain label shown under each sample.
    var title: String {
        switch self {
        case .tintOnly: "Clear tint (no blur)"
        case .underWindow: "Under-window effect"
        case .fullScreenUI: "Full-screen UI effect"
        case .appKitGlassClear: "AppKit Clear Glass"
        case .swiftUIGlassClear: "SwiftUI Clear Glass"
        case .swiftUIMaterial: "SwiftUI Ultra-Thin"
        }
    }

    /// The exact public API used by this option.
    var apiNote: String {
        switch self {
        case .tintOnly: "NSWindow clear + Smoke tint only"
        case .underWindow: "NSVisualEffectView (.underWindowBackground) + tint"
        case .fullScreenUI: "NSVisualEffectView (.fullScreenUI) + 10% tint"
        case .appKitGlassClear: "NSGlassEffectView (.clear) + tintColor"
        case .swiftUIGlassClear: "glassEffect(.clear.tint(...))"
        case .swiftUIMaterial: ".ultraThinMaterial + tint"
        }
    }
}

/// The background placed behind the surface samples.
enum SurfaceBackdrop: String, CaseIterable, Identifiable, Equatable, Sendable {
    /// The real macOS desktop and any windows behind Lab.
    case desktop
    /// Rich teal and warm terracotta silk folds.
    case busy
    /// Very bright sunlit paper and warm sky highlights.
    case bright
    /// Very dark obsidian with sharp luminous cyan and amber streaks.
    case dark

    var id: Self { self }

    /// Display name for the picker.
    var title: String {
        switch self {
        case .desktop: "Real desktop"
        case .busy: "Busy wallpaper"
        case .bright: "Very bright"
        case .dark: "Very dark"
        }
    }
}

/// Which comparison layout is shown in the Surfaces experiment.
enum SurfaceMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    /// All public sidebar options side by side.
    case sidebar
    /// All public start-page options side by side.
    case startPage
    /// One sidebar option and one start page or website at full window size.
    case fullWindow

    var id: Self { self }

    /// Display name for the mode picker.
    var title: String {
        switch self {
        case .sidebar: "Sidebar"
        case .startPage: "Start page"
        case .fullWindow: "Full window"
        }
    }
}

/// What the main pane shows in full-window preview mode.
enum FullWindowContent: String, CaseIterable, Identifiable, Equatable, Sendable {
    /// The see-through start page.
    case startPage
    /// The sample article page.
    case website

    var id: Self { self }

    /// Display name for the content picker.
    var title: String {
        switch self {
        case .startPage: "Start page"
        case .website: "Website"
        }
    }
}

extension EnvironmentValues {
    /// Whether start page samples use the stronger, readable tint.
    @Entry var usesReadableTint = false
}

/// Exact Smoke colors from the design specification for dark and light modes.
enum SurfacePalette {
    /// Returns the primary text color for dark or light mode.
    static func primaryText(dark: Bool) -> Color {
        dark ? .white : Color(red: 13 / 255, green: 34 / 255, blue: 41 / 255)
    }

    /// Returns the secondary text color at 76% opacity.
    static func secondaryText(dark: Bool) -> Color {
        primaryText(dark: dark).opacity(0.76)
    }

    /// Returns the muted text color for pinned tabs that are not open.
    static func inactivePinText(dark: Bool) -> Color {
        primaryText(dark: dark).opacity(dark ? 0.62 : 0.64)
    }

    /// Returns the faint text color for the shortcut beside "New tab".
    static func faintText(dark: Bool) -> Color {
        primaryText(dark: dark).opacity(dark ? 0.56 : 0.62)
    }

    /// Returns the fill color for the selected sidebar row.
    static func selectedRow(dark: Bool) -> Color {
        primaryText(dark: dark).opacity(dark ? 0.15 : 0.10)
    }

    /// Returns the hairline divider color for dark or light mode.
    static func thinLine(dark: Bool) -> Color {
        primaryText(dark: dark).opacity(dark ? 0.20 : 0.16)
    }

    /// Returns the subtle pill fill for sidebar address controls.
    static func controlFill(dark: Bool) -> Color {
        primaryText(dark: dark).opacity(dark ? 0.11 : 0.08)
    }

    /// Returns the glass-like fill for the start-page search pill and shelf plate.
    static func startPageControlFill(dark: Bool, solid: Bool) -> Color {
        if solid {
            return dark
                ? Color(red: 28 / 255, green: 42 / 255, blue: 49 / 255)
                : Color(red: 229 / 255, green: 236 / 255, blue: 238 / 255)
        }
        return primaryText(dark: dark).opacity(dark ? 0.11 : 0.07)
    }

    /// Returns the hairline border color around pills and plates.
    static func edgeBorder(dark: Bool) -> Color {
        Color.white.opacity(dark ? 0.28 : 0.85)
    }

    /// Returns the Smoke sidebar tint layered over behind-window blur.
    static func sidebarTint(dark: Bool, opacity: Double? = nil) -> Color {
        let alpha = opacity ?? (dark ? 0.66 : 0.64)
        return dark
            ? Color(red: 17 / 255, green: 23 / 255, blue: 30 / 255).opacity(alpha)
            : Color(red: 246 / 255, green: 249 / 255, blue: 249 / 255).opacity(alpha)
    }

    /// Returns the Smoke tint alpha-composited with the page color for Liquid Glass.
    ///
    /// Matches source-over compositing of `#1F7F86` (22% dark, 15% light) over `#11171E` 66% / `#F6F9F9` 64%.
    static func sidebarGlassTint(dark: Bool, showPageTint: Bool) -> Color {
        guard showPageTint else { return sidebarTint(dark: dark) }
        if dark {
            return Color(red: 21 / 255, green: 54 / 255, blue: 61 / 255).opacity(0.735)
        } else {
            return Color(red: 200 / 255, green: 223 / 255, blue: 224 / 255).opacity(0.694)
        }
    }

    /// Returns the AppKit tint color for regular Liquid Glass sidebars.
    ///
    /// Matches ``sidebarGlassTint(dark:showPageTint:)`` in sRGB.
    static func sidebarNSTint(dark: Bool, showPageTint: Bool) -> NSColor {
        if showPageTint {
            return dark
                ? NSColor(srgbRed: 21 / 255, green: 54 / 255, blue: 61 / 255, alpha: 0.735)
                : NSColor(srgbRed: 200 / 255, green: 223 / 255, blue: 224 / 255, alpha: 0.694)
        }
        return dark
            ? NSColor(srgbRed: 17 / 255, green: 23 / 255, blue: 30 / 255, alpha: 0.66)
            : NSColor(srgbRed: 246 / 255, green: 249 / 255, blue: 249 / 255, alpha: 0.64)
    }

    /// Returns the opaque sidebar background used when Reduce Transparency is on.
    static func solidSidebar(dark: Bool) -> Color {
        dark
            ? Color(red: 17 / 255, green: 23 / 255, blue: 30 / 255)
            : Color(red: 236 / 255, green: 242 / 255, blue: 243 / 255)
    }

    /// Returns the page-color wash layered over the sidebar when a website is open.
    static func pageTint(dark: Bool) -> Color {
        Color(red: 31 / 255, green: 127 / 255, blue: 134 / 255).opacity(dark ? 0.22 : 0.15)
    }

    /// Returns the translucent tint placed over the desktop on the start page.
    ///
    /// - Parameters:
    ///   - dark: Whether dark mode is active.
    ///   - readable: Whether to use the stronger tint, tested over three sample wallpapers,.
    /// - Returns: The tint as a SwiftUI color.
    static func startPageTint(dark: Bool, readable: Bool) -> Color {
        Color(nsColor: startPageNSTint(dark: dark, readable: readable))
    }

    /// Returns the shade behind the words of the start page.
    static func startPageShade(dark: Bool) -> Color { Color(white: dark ? 0 : 1).opacity(0.30) }

    /// Returns the AppKit tint color for clear Liquid Glass start pages.
    ///
    /// ``startPageTint(dark:readable:)`` is the same color for SwiftUI.
    static func startPageNSTint(dark: Bool, readable: Bool) -> NSColor {
        dark
            ? NSColor(srgbRed: 6 / 255, green: 18 / 255, blue: 24 / 255, alpha: readable ? 0.58 : 0.30)
            : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: readable ? 0.53 : 0.26)
    }

    /// Returns the opaque start-page background used when Reduce Transparency is on.
    static func solidStartPage(dark: Bool) -> Color {
        dark
            ? Color(red: 13 / 255, green: 24 / 255, blue: 30 / 255)
            : Color(red: 242 / 255, green: 246 / 255, blue: 247 / 255)
    }
}
