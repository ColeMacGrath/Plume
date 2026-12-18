import SwiftUI

/// The shared dimensions, typography, motion and appearance of Plume's native controls.
struct Theme {
    /// Initial size of an ordinary window before macOS restores its frame.
    static let window = CGSize(width: 1320, height: 816)
    /// Room for the controls and a narrow page with a wrapped question.
    static let minimum = CGSize(width: 760, height: 480)
    /// The recommended radius for a window-shaped surface inside the native window.
    static let windowRadius: CGFloat = 18
    /// Space reserved for the sidebar and the system window buttons.
    static let sidebar: CGFloat = 248
    /// Height of the draggable window header.
    static let header: CGFloat = 54
    /// Height of an address field.
    static let address: CGFloat = 36
    /// Height of one destination.
    static let row: CGFloat = 32
    /// Side of a site icon.
    static let icon: CGFloat = 18
    /// Corner radius of a site icon.
    static let iconRadius: CGFloat = 5
    /// Width of the hidden sidebar's reveal area.
    static let edge: CGFloat = 18
    /// Width of the start page column.
    static let column: CGFloat = 748
    /// Height of the start page search field.
    static let search: CGFloat = 56
    /// Width of a command palette.
    static let commandWidth: CGFloat = 640
    /// Top inset for a command palette.
    static let commandInset: CGFloat = 168
    /// Width of a native question.
    static let question: CGFloat = 460
    /// Radius of a native question or command palette.
    static let cardRadius: CGFloat = 22
    /// Maximum height of the compact tab picker.
    static let picker: CGFloat = 140
    /// Width reserved for the system window controls.
    static let trafficLights: CGFloat = 88
    /// Symbol size for a recovery page.
    static let recoverySymbol = Font.largeTitle
    /// Width for detailed site settings.
    static let settings: CGFloat = 600
    /// Height reserved for remembered permissions.
    static let decisions: CGFloat = 88
    /// Preferred line length of a recovery detail or website identity.
    static let line: CGFloat = 340
    /// Width of a compact application alert.
    static let alert: CGFloat = 360
    /// Width range for the location inspector.
    static let inspector: ClosedRange<CGFloat> = 400...640
    /// Ideal size of the location inspector.
    static let inspectorSize = CGSize(width: 440, height: 330)
    /// Minimum height of a recovery message.
    static let recovery: CGFloat = 280
    /// Size of a recovery symbol plate.
    static let emblem: CGFloat = 68
    /// Side of a question's symbol plate.
    static let badge: CGFloat = 44
    /// Radius of the full-screen notice.
    static let noticeRadius: CGFloat = 26
    /// Thickness of the line separating pinned and ordinary tabs.
    static let rule: CGFloat = 1
    /// Type for an initial inside a small site tile.
    static let monogram = Font.system(size: 12, weight: .bold, design: .rounded)
    /// Colors for fallback site tiles, independent of the site's own content.
    static let tiles: [Color] = [
        Color(.sRGB, red: 0.08, green: 0.45, blue: 0.46),
        Color(.sRGB, red: 0.22, green: 0.34, blue: 0.73),
        Color(.sRGB, red: 0.62, green: 0.23, blue: 0.42),
        Color(.sRGB, red: 0.39, green: 0.31, blue: 0.64),
        Color(.sRGB, red: 0.63, green: 0.34, blue: 0.10),
    ]
    /// Foreground for the fallback tile.
    static let tileInk = Color.white
    /// Fine separator spacing.
    static let hair: CGFloat = 2
    /// Distance between closely related labels.
    static let compact: CGFloat = 4
    /// Vertical inset of a one-line status.
    static let status: CGFloat = 6
    /// Row radius and gap between controls.
    static let gap: CGFloat = 8
    /// Address radius and outer inset for sidebar controls.
    static let inset: CGFloat = 10
    /// Spacing between text and secondary controls.
    static let space: CGFloat = 12
    /// Spacing between distinct elements within a group.
    static let group: CGFloat = 14
    /// Floating sidebar radius and indentation for related tabs.
    static let indent: CGFloat = 16
    /// Internal margin for a card.
    static let margin: CGFloat = 20
    /// Outer margin of a presentation.
    static let outer: CGFloat = 24
    /// Standard control and reading text.
    static let body = Font.system(size: 14)
    /// The host of a web request.
    static let host = Font.system(size: 14, weight: .semibold, design: .monospaced)
    /// The name of a space.
    static let heading = Font.system(size: 22, weight: .bold)
    /// The title of a question.
    static let title = Font.system(size: 18, weight: .semibold)
    /// The name on the start page.
    static let name = Font.system(size: 62, weight: .bold)
    /// The date on the start page.
    static let date = Font.system(size: 16, weight: .medium)
    /// Duration of a tab or download list fade in seconds.
    static let fade = 0.16
    /// Duration of the question highlight and backdrop fade in seconds.
    static let questionFade = 0.10
    /// Duration of the sidebar slide for pointer, button and keyboard changes in seconds.
    static let slide = 0.30
    /// Duration of the shelf expansion in seconds.
    static let genie = 0.52
    /// A neutral page while web content loads.
    static let page = Color(nsColor: .textBackgroundColor)
    /// Window background when there is no document.
    static let canvas = Color(nsColor: .windowBackgroundColor)
    /// Area behind a decision while a page is being protected.
    static let shieldDelay = Duration.milliseconds(180)
    /// The current appearance.
    let dark: Bool
    /// Whether faint foreground colors should be replaced by full-strength ink.
    var increased = false

    private static let navy = Color(.sRGB, red: 13 / 255, green: 34 / 255, blue: 41 / 255)
    /// The main text color for a native surface.
    var ink: Color { dark ? .white : Self.navy }
    /// Secondary text with additional contrast for glass.
    var muted: Color { ink.opacity(increased ? 1 : (dark ? 0.76 : 0.90)) }
    /// Inactive text with a readable minimum opacity over glass.
    var inactive: Color { ink.opacity(inactiveOpacity) }
    /// Minimum strength of closed destination text and symbols.
    var inactiveOpacity: Double { increased ? 1 : (dark ? 0.70 : 0.90) }
    /// A stable opaque surface for privacy questions and reduced transparency.
    var surface: Color {
        dark
            ? Color(.sRGB, red: 17 / 255, green: 23 / 255, blue: 30 / 255)
            : Color(.sRGB, red: 246 / 255, green: 249 / 255, blue: 249 / 255)
    }
    /// A quiet fill behind address text and the search prompt, independent of the wallpaper.
    var field: Color {
        dark
            ? Color(.sRGB, red: 48 / 255, green: 60 / 255, blue: 69 / 255)
            : Color(.sRGB, red: 226 / 255, green: 233 / 255, blue: 235 / 255)
    }
    /// The color over the sidebar material.
    var tint: Color { surface.opacity(dark ? 0.66 : 0.64) }
    /// A stronger tint for an overlay sidebar.
    var floating: Color { surface.opacity(0.82) }
    /// The readable tint selected for the start page.
    var desktop: Color {
        dark ? Color(.sRGB, red: 6 / 255, green: 18 / 255, blue: 24 / 255, opacity: 0.58) : Color.white.opacity(0.53)
    }
    /// The backing of the selected row.
    var selected: Color { ink.opacity(dark ? 0.15 : 0.10) }
    /// A line between groups or around a floating surface.
    var divider: Color { ink.opacity(increased ? 0.55 : (dark ? 0.20 : 0.16)) }
    /// Accent on the symbol distinguishing a native question from a website message.
    var accent: Color {
        dark
            ? Color(.sRGB, red: 0.44, green: 0.86, blue: 0.84)
            : Color(.sRGB, red: 0.02, green: 0.36, blue: 0.38)
    }
    /// A gentle veil over the document behind a question.
    var shade: Color { Color.black.opacity(dark ? 0.38 : 0.20) }
    /// Soft shadow around native questions.
    var shadow: Color { Color.black.opacity(dark ? 0.42 : 0.18) }
    /// Tint of the floating command field.
    var command: Color {
        dark
            ? Color(.sRGB, red: 15 / 255, green: 22 / 255, blue: 28 / 255, opacity: 0.84)
            : Color(.sRGB, red: 250 / 255, green: 253 / 255, blue: 253 / 255, opacity: 0.88)
    }
}

extension EnvironmentValues {
    /// Colors selected from this view's appearance and contrast preferences.
    var plumeTheme: Theme { Theme(dark: colorScheme == .dark, increased: colorSchemeContrast == .increased) }
}
