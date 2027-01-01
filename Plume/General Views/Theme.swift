import SwiftUI

/// The shared dimensions, typography, motion and appearance of Plume's native controls.
struct Theme {
    /// Initial size of an ordinary window before macOS restores its frame.
    static let window = CGSize(width: 1320, height: 816)
    /// Room for the controls and a narrow page with a wrapped question.
    static let minimum = CGSize(width: 760, height: 480)
    /// Initial size of the feather game’s window.
    static let gameWindow = CGSize(width: 900, height: 760)
    /// Room for both lanes, the score and the card.
    static let gameMinimum = CGSize(width: 360, height: 460)
    /// The recommended radius for a window-shaped surface inside the native window.
    static let windowRadius: CGFloat = 18
    /// Space reserved for the sidebar and the system window buttons.
    nonisolated static let sidebar: CGFloat = 248
    /// The narrowest and widest full sidebar.
    nonisolated static let sidebarRange: ClosedRange<CGFloat> = 208...360
    /// Width of the sidebar with icons only.
    nonisolated static let rail: CGFloat = 76
    /// The least width a page keeps beside the full sidebar, enough for two panes.
    nonisolated static let document: CGFloat = 512
    /// Width of the area that resizes the sidebar.
    static let handle: CGFloat = 8
    /// Size of the grip that appears on that edge.
    static let grip = CGSize(width: 4, height: 42)
    /// Distance between keyboard steps of the sidebar’s width.
    static let widthStep: CGFloat = 16
    /// Height of the two-line address in the sidebar.
    static let site: CGFloat = 52
    /// Radius of the two-line address.
    static let siteRadius: CGFloat = 14
    /// Height of a pinned tile in the full sidebar.
    static let tile: CGFloat = 46
    /// Radius of a pinned tile.
    static let tileRadius: CGFloat = 13
    /// Space between pinned tiles.
    nonisolated static let tileGap: CGFloat = 7
    /// Side of the site icon in a tile and in the rail.
    static let tileIcon: CGFloat = 21
    /// Size of one destination in the rail.
    static let railTile = CGSize(width: 46, height: 38)
    #if os(macOS)
        /// Height of a tab with its name.
        static let tab: CGFloat = 34
        /// Height of a tab in a call, which adds a second line.
        static let callTab: CGFloat = 44
        /// Size of the area that closes a tab with its name.
        static let tabClose = CGSize(width: 24, height: 32)
        /// Side of a small control without a border.
        static let control: CGFloat = 32
        /// Height of the space’s name above its tabs.
        static let spaceRow: CGFloat = 24
        /// Width of one space beside the other controls of the last line.
        static let spaceStep: CGFloat = 20
    #else
        // A finger needs more room than a pointer.
        /// Height of a tab with its name.
        static let tab: CGFloat = 44
        /// Height of a tab in a call, which adds a second line.
        static let callTab: CGFloat = 52
        /// Size of the area that closes a tab with its name.
        static let tabClose = CGSize(width: 44, height: 44)
        /// Side of a small control without a border.
        static let control: CGFloat = 44
        /// Height of the space’s name above its tabs.
        static let spaceRow: CGFloat = 40
        /// Width of one space beside the other controls of the last line.
        static let spaceStep: CGFloat = 28
    #endif
    /// Radius of a tab with its name, and the space after its icon.
    static let tabRadius: CGFloat = 11
    /// Side of the dot on an open pin, shown only with Differentiate Without Color.
    static let dot: CGFloat = 4
    /// Thickness of the ring around the selected tile.
    static let ring: CGFloat = 1.5
    /// Side of the circle with the space’s initial in the rail.
    static let initial: CGFloat = 26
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
    /// Tracking for the large space heading.
    static let nameTracking: CGFloat = -3
    /// Space between the date and the search field, with room for the name of the space.
    static let searchGap: CGFloat = 46
    /// Point size of the time on the start page.
    nonisolated static let clock: CGFloat = 112
    /// Reserved height for the caption and the shelf.
    static let shelfArea: CGFloat = 198
    /// Height of the shelf glass.
    static let plate: CGFloat = 76
    /// The rounded type used on a pin without a site image.
    static let pinLetter = Font.system(size: 25, weight: .semibold, design: .rounded)
    /// Tile colors for the eight offline examples, also used for site initials.
    static let shelfTiles: [Color] = [
        Color(.sRGB, red: 0.18, green: 0.43, blue: 0.78),
        Color(.sRGB, red: 0.80, green: 0.28, blue: 0.23),
        Color(.sRGB, red: 0.71, green: 0.18, blue: 0.41),
        Color(.sRGB, red: 0.10, green: 0.49, blue: 0.45),
        Color(.sRGB, red: 0.51, green: 0.31, blue: 0.20),
        Color(.sRGB, red: 0.19, green: 0.39, blue: 0.50),
        Color(.sRGB, red: 0.35, green: 0.33, blue: 0.31),
        Color(.sRGB, red: 0.60, green: 0.40, blue: 0.12),
    ]
    /// Width of the start page column.
    static let column: CGFloat = 748
    /// Height of the start page search field.
    static let search: CGFloat = 56
    /// Width of a command palette.
    static let commandWidth: CGFloat = 640
    /// Height of one result in the command bar.
    static let commandRow: CGFloat = 44
    /// Width reserved for the real site in a result.
    static let commandHost: CGFloat = 182
    /// Maximum space for the field, six matches and the suggestion setting.
    static let commandHeight: CGFloat = 420
    /// Top inset for a command palette.
    static let commandInset: CGFloat = 168
    /// Width of a native question.
    static let question: CGFloat = 352
    /// Maximum width of a message with a reply or a long explanation.
    static let message: CGFloat = 400
    /// Maximum height of untrusted message text before it scrolls independently.
    static let messageHeight: CGFloat = 104
    /// Limits the expanded site controls while leaving them scrollable on small screens.
    static let siteDetailsHeight: CGFloat = 720
    #if os(macOS)
        /// Compact heading for a question beside its verified origin.
        static let questionTitle = Font.system(size: 15, weight: .semibold)
    #else
        /// Compact heading for a question beside its verified origin.
        static let questionTitle = Font.subheadline.weight(.semibold)
    #endif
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
    /// A stable content area for all six Mac settings panes, below the native toolbar.
    static let settingsPane = CGSize(width: 704, height: 500)
    /// Height reserved for remembered permissions.
    static let decisions: CGFloat = 88
    /// Maximum width for a built-in browser recovery page before horizontal padding.
    static let recoveryWidth: CGFloat = 520
    /// Preferred line length for a compact website identity.
    static let line: CGFloat = 340
    /// Width of a compact application alert.
    static let alert: CGFloat = 360
    /// Minimum height of a recovery message.
    static let recovery: CGFloat = 360
    /// Size of a sidebar preview image above the hovered page.
    static let tabPreview = CGSize(width: 260, height: 156)
    /// Width of the drawing in an empty list or panel.
    static let sceneMessage: CGFloat = 260
    /// Tracking of the heading below a drawing.
    static let sceneTracking: CGFloat = -0.6
    /// Height of the banner in Settings.
    static let banner: CGFloat = 138
    /// The warm light of drawings and the About window.
    static let sun = Color(.sRGB, red: 1, green: 0.68, blue: 0.35)
    /// Size of a recovery symbol plate.
    static let emblem: CGFloat = 68
    /// Side of a question's symbol plate.
    static let badge: CGFloat = 32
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
    nonisolated static let hair: CGFloat = 2
    /// Distance between closely related labels.
    static let compact: CGFloat = 4
    /// Vertical inset of a one-line status.
    static let status: CGFloat = 6
    /// Row radius and gap between controls.
    static let gap: CGFloat = 8
    /// Address radius and outer inset for sidebar controls.
    nonisolated static let inset: CGFloat = 10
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
    #if os(macOS)
        /// Standard control and reading text.
        static let body = Font.system(size: 14)
        /// The host of a web request.
        static let host = Font.system(size: 14, weight: .semibold, design: .monospaced)
        /// The name of a space.
        static let heading = Font.system(size: 22, weight: .bold)
        /// The name of a space above the sidebar’s tabs.
        static let spaceName = Font.system(size: 13, weight: .semibold)
        /// The verified host under a page’s title.
        static let siteHost = Font.system(size: 12, weight: .medium)
        /// The title of a question.
        static let title = Font.system(size: 18, weight: .semibold)
        /// The heading below a drawing.
        static let sceneHeading = Font.system(size: 30, weight: .bold)
        /// An explanation under a control.
        static let note = Font.callout
        /// A plain line of status between the controls of a panel.
        static let statusLine = Font.body
        /// The size of the controls in a compact panel.
        static let panelControl = ControlSize.small
        /// The size of the answers to a question.
        static let answerControl = ControlSize.regular
        /// The words of the answers to a question.
        static let answer = Font.callout
    #else
        // Text on iPhone and iPad follows the size that the person chose for every app.
        /// Standard control and reading text.
        static let body = Font.subheadline
        /// The host of a web request.
        static let host = Font.subheadline.monospaced().weight(.semibold)
        /// The name of a space.
        static let heading = Font.title2.bold()
        /// The name of a space above the sidebar’s tabs.
        static let spaceName = Font.footnote.weight(.semibold)
        /// The verified host under a page’s title.
        static let siteHost = Font.caption.weight(.medium)
        /// The title of a question.
        static let title = Font.headline
        /// The heading below a drawing.
        static let sceneHeading = Font.title.bold()
        /// An explanation under a control.
        static let note = Font.footnote
        /// A plain line of status between the controls of a panel.
        static let statusLine = Font.subheadline
        /// The size of the controls in a compact panel.
        ///
        /// Small ones are hard to hit with a finger.
        static let panelControl = ControlSize.regular
        /// The size of the answers to a question.
        static let answerControl = ControlSize.large
        /// The words of the answers to a question.
        static let answer = Font.body
    #endif
    /// Plume’s name in Settings, and the letter of a pin on its way to a page.
    static let name = Font.system(size: 62, weight: .bold)
    #if os(macOS)
        /// The date on the start page.
        static let date = Font.system(size: dateSize, weight: .medium)
    #else
        /// The date on the start page.
        static let date = Font.callout.weight(.medium)
    #endif
    /// Point size shared by the date and the native search field.
    static let dateSize: CGFloat = 16
    /// Time in seconds to catch up to the latest reported page progress.
    static let loadStep = 0.12
    /// Duration of a tab or download list fade in seconds.
    static let fade = 0.16
    /// Duration of the question highlight and backdrop fade in seconds.
    static let questionFade = 0.10
    /// Time for a shielded question to open before the controls accept input.
    static let questionOpen = 0.17
    /// Time for the empty glass to return inside the dismissal shield.
    static let questionClose = 0.12
    /// Duration of the sidebar slide for pointer, button and keyboard changes in seconds.
    static let slide = 0.30
    /// Time for the sidebar to settle after a drag crosses into another size, in seconds.
    static let snap = 0.24
    /// Duration of the shelf expansion in seconds.
    static let genie = 0.52
    /// Time for a new file to fly from the click to the Downloads button in seconds.
    static let flight = 0.64
    /// The share of that time in which the file still rises.
    static let flightRise = 0.34
    /// How far the file rises before it falls into the button.
    static let flightLift: CGFloat = 64
    /// Time between two files that start together in seconds.
    static let flightGap = 0.11
    /// The most files that fly for one group of downloads.
    static let flights = 5
    /// Size of the flying file.
    static let file = CGSize(width: 40, height: 48)
    /// Time for the button to squash and settle when a file lands in seconds.
    static let bump = 0.42
    /// Width of the notice beside the Downloads button.
    static let ticket: CGFloat = 330
    /// Least height of that notice.
    static let ticketHeight: CGFloat = 72
    /// Side of the button that catches a file while the sidebar is hidden.
    static let landing: CGFloat = 44
    /// How long the notice shows a file on its way.
    static let ticketStart = Duration.milliseconds(2600)
    /// How long the notice shows a saved file.
    static let ticketSaved = Duration.milliseconds(3200)
    /// How long the notice shows a failed download, which may need an answer.
    static let ticketFailed = Duration.seconds(6)
    /// A neutral page while web content loads.
    static let page = system(.page)
    /// Window background when there is no document.
    static let canvas = system(.canvas)

    private enum Backdrop { case page, canvas }
    private static func system(_ backdrop: Backdrop) -> Color {
        #if os(macOS)
            Color(nsColor: backdrop == .page ? .textBackgroundColor : .windowBackgroundColor)
        #else
            Color(uiColor: backdrop == .page ? .systemBackground : .secondarySystemBackground)
        #endif
    }
    /// Time the page stays covered after a question closes, so the closing click can’t reach it.
    static let shieldDelay = Duration.milliseconds(180)
    /// Time a question must be readable before a button can agree to it.
    static let answerDelay = QuestionTiming.readable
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
    /// The tint of the fixed sidebar and any glass over a page, whose colors a site chooses.
    var tint: Color { surface.opacity(dark ? 0.66 : 0.64) }
    /// The light tint over the wallpaper on the start page.
    var startTint: Color { surface.opacity(0.10) }
    /// The shade behind the words of a start page.
    var startShade: Color { dark ? Color(.sRGB, white: 0, opacity: 0.30) : Color(.sRGB, white: 1, opacity: 0.30) }
    /// A stronger tint for an overlay sidebar.
    var floating: Color { surface.opacity(0.82) }
    /// The backing of the selected row.
    var selected: Color { ink.opacity(dark ? 0.15 : 0.10) }
    /// The quiet backing of a pinned tile.
    var tileFill: Color { ink.opacity(dark ? 0.09 : 0.055) }
    /// The backing of a destination under the pointer.
    var hover: Color { ink.opacity(dark ? 0.11 : 0.07) }
    /// A line between groups or around a floating surface.
    var divider: Color { ink.opacity(increased ? 0.55 : (dark ? 0.20 : 0.16)) }
    /// Accent on the symbol distinguishing a native question from a website message.
    var accent: Color {
        dark
            ? Color(.sRGB, red: 0.44, green: 0.86, blue: 0.84)
            : Color(.sRGB, red: 0.02, green: 0.36, blue: 0.38)
    }
    /// The fill of a main action, dark enough for a white label in both appearances.
    static let action = Color(.sRGB, red: 0.02, green: 0.38, blue: 0.41)
    /// The hang-up symbol, readable on plain and selected rows.
    var hangUp: Color {
        dark
            ? Color(.sRGB, red: 1, green: 0.55, blue: 0.51)
            : Color(.sRGB, red: 0.72, green: 0.07, blue: 0.09)
    }
    /// The front of a letter, page or file in a drawing.
    var paper: Color { Color(rgb: dark ? 0x33414b : 0xffffff) }
    /// A fold of drawn paper turned away from the light.
    var paperShade: Color { Color(rgb: dark ? 0x28343d : 0xedf3f4) }
    /// The outline of drawn paper.
    var paperEdge: Color { Color(rgb: dark ? 0x566772 : 0xc9d6da) }
    /// Pencil lines in a drawing.
    var pencil: Color { Color(rgb: dark ? 0x8b9ca6 : 0x8fa3aa) }
    /// Metal parts of a drawing.
    var metal: Color { Color(rgb: dark ? 0xc3d0d6 : 0x40545c) }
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
