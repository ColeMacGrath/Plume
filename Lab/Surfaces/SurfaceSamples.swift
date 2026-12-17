import SwiftUI

/// One sample row in the sidebar preview.
struct SurfaceSampleTab: Identifiable, Equatable {
    /// Stable row identifier.
    let id: String
    /// Tab title.
    let title: String
    /// SF Symbol name for the site icon.
    let symbol: String
    /// Icon tile color when open.
    let color: Color
    /// Whether the tab is currently open (bright) or sleeping/closed (muted).
    let isOpen: Bool
    /// Whether the tab is highlighted when a website is active.
    let isDefaultSelected: Bool
    /// Whether the row is indented as a nested tab.
    let isNested: Bool

    /// Pinned rows matching `Design/07` and `08`.
    static let pinned: [Self] = [
        .init(
            id: "mail", title: "Mail", symbol: "envelope.fill", color: Color(red: 0.24, green: 0.50, blue: 0.85),
            isOpen: true, isDefaultSelected: false, isNested: false),
        .init(
            id: "cal", title: "Calendar", symbol: "calendar", color: Color(red: 0.85, green: 0.33, blue: 0.29),
            isOpen: false, isDefaultSelected: false, isNested: false),
        .init(
            id: "music", title: "Music", symbol: "music.note", color: Color(red: 0.76, green: 0.25, blue: 0.49),
            isOpen: true, isDefaultSelected: false, isNested: false),
        .init(
            id: "maps", title: "Maps", symbol: "mappin.and.ellipse", color: Color(red: 0.18, green: 0.56, blue: 0.51),
            isOpen: false, isDefaultSelected: false, isNested: false),
        .init(
            id: "stays", title: "Stays", symbol: "house.fill", color: Color(red: 0.54, green: 0.35, blue: 0.24),
            isOpen: false, isDefaultSelected: false, isNested: false),
        .init(
            id: "trains", title: "Trains", symbol: "tram.fill", color: Color(red: 0.24, green: 0.43, blue: 0.54),
            isOpen: false, isDefaultSelected: false, isNested: false),
    ]

    /// Open rows matching `Design/07` and `08`.
    static let open: [Self] = [
        .init(
            id: "tide", title: "Winter in the tide pools", symbol: "water.waves",
            color: Color(red: 0.12, green: 0.50, blue: 0.53), isOpen: true, isDefaultSelected: true, isNested: false),
        .init(
            id: "stars", title: "How sea stars heal", symbol: "star.fill",
            color: Color(red: 0.79, green: 0.38, blue: 0.25), isOpen: true, isDefaultSelected: false, isNested: true),
        .init(
            id: "tables", title: "December tide tables", symbol: "moon.fill",
            color: Color(red: 0.20, green: 0.34, blue: 0.55), isOpen: true, isDefaultSelected: false, isNested: true),
        .init(
            id: "film", title: "Film scans, roll 12", symbol: "film",
            color: Color(red: 0.42, green: 0.38, blue: 0.35), isOpen: true, isDefaultSelected: false, isNested: false),
        .init(
            id: "rye", title: "Overnight rye", symbol: "sun.max.fill",
            color: Color(red: 0.66, green: 0.45, blue: 0.17), isOpen: true, isDefaultSelected: false, isNested: false),
    ]
}

/// Renders Plume's Smoke sidebar content over one surface option, matching `Design/07` and `08`.
struct SidebarSampleView: View {
    /// Surface option being rendered.
    let option: SidebarSurfaceOption
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether to wash the sidebar with the open page's teal color.
    let showPageTint: Bool
    /// Whether a website is active (highlights the selected tab and shows its domain).
    let hasActiveWebsite: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool
    /// Corner radius for the sidebar container.
    let cornerRadius: CGFloat
    /// Whether to show the option title and API caption at the bottom.
    let showCaption: Bool
    /// Whether to draw stand-in traffic lights (only in side-by-side comparison cards).
    let showWindowDots: Bool

    var body: some View {
        SidebarSurface(
            option: option, isDark: isDark, showPageTint: showPageTint, reduceTransparency: reduceTransparency,
            cornerRadius: cornerRadius
        ) {
            VStack(alignment: .leading, spacing: 0) {
                SidebarHeaderRow(isDark: isDark, showWindowDots: showWindowDots)
                SidebarAddressPill(
                    isDark: isDark, address: hasActiveWebsite ? "tidewater.example" : "Search or enter address"
                )
                .padding(.top, 10)
                HStack(spacing: 6) {
                    Text(verbatim: "Personal")
                        .font(.system(size: 22, weight: .bold))
                        .tracking(-0.4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
                .padding(.horizontal, 8)
                .padding(.top, 24)

                VStack(spacing: 2) {
                    ForEach(SurfaceSampleTab.pinned) { tab in
                        SidebarTabRow(tab: tab, isSelected: hasActiveWebsite && tab.isDefaultSelected, isDark: isDark)
                    }
                }
                .padding(.top, 16)

                Rectangle()
                    .fill(SurfacePalette.thinLine(dark: isDark))
                    .frame(height: 1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)

                VStack(spacing: 2) {
                    ForEach(SurfaceSampleTab.open) { tab in
                        SidebarTabRow(tab: tab, isSelected: hasActiveWebsite && tab.isDefaultSelected, isDark: isDark)
                    }
                }

                Spacer(minLength: 8)

                SidebarFooterBar(isDark: isDark)

                if showCaption {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: option.title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
                        Text(verbatim: option.apiNote)
                            .font(.system(size: 10))
                            .foregroundStyle(SurfacePalette.secondaryText(dark: isDark))
                            .lineLimit(2)
                    }
                    .padding(.top, 8)
                    .padding(.horizontal, 6)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(option.title) sidebar sample"))
            .accessibilityAddTraits(.isImage)
        }
        .overlay {
            if cornerRadius > 0 && (reduceTransparency || (option != .swiftUIGlass && option != .appKitGlass)) {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(SurfacePalette.thinLine(dark: isDark), lineWidth: 1)
            }
        }
    }
}

/// Top controls row inside the sample sidebar.
private struct SidebarHeaderRow: View {
    let isDark: Bool
    let showWindowDots: Bool

    var body: some View {
        HStack {
            if showWindowDots {
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 12, height: 12)
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
                    Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25)).frame(width: 12, height: 12)
                }
                .padding(.leading, 4)
            }
            Spacer()
            HStack(spacing: 12) {
                Image(systemName: "sidebar.left")
                Image(systemName: "chevron.left")
                Image(systemName: "chevron.right")
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
            .padding(.trailing, 6)
        }
        .frame(height: 32)
    }
}

/// Address field pill matching `Look.md` (36 pt high, radius 10).
private struct SidebarAddressPill: View {
    let isDark: Bool
    let address: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock")
                .font(.system(size: 11, weight: .medium))
            Text(verbatim: address)
                .font(.system(size: 14))
                .lineLimit(1)
                .minimumScaleFactor(0.9)
            Spacer()
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(SurfacePalette.controlFill(dark: isDark), in: .rect(cornerRadius: 10))
    }
}

/// One tab row matching `Look.md` (32 pt high, 18 pt icon, radius 8, nested +16 pt).
private struct SidebarTabRow: View {
    let tab: SurfaceSampleTab
    let isSelected: Bool
    let isDark: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: tab.symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tab.isOpen ? Color.white : SurfacePalette.inactivePinText(dark: isDark))
                .frame(width: 18, height: 18)
                .background(
                    tab.isOpen ? tab.color : SurfacePalette.primaryText(dark: isDark).opacity(isDark ? 0.16 : 0.12),
                    in: .rect(cornerRadius: 5))
            Text(verbatim: tab.title)
                .font(.system(size: 14, weight: isSelected ? .semibold : (tab.isOpen ? .medium : .regular)))
                .foregroundStyle(
                    tab.isOpen ? SurfacePalette.primaryText(dark: isDark) : SurfacePalette.inactivePinText(dark: isDark)
                )
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, tab.isNested ? 24 : 8)
        .padding(.trailing, 8)
        .frame(height: 32)
        .background(isSelected ? SurfacePalette.selectedRow(dark: isDark) : .clear, in: .rect(cornerRadius: 8))
    }
}

/// Bottom sidebar bar matching `Design/07` and `08`.
private struct SidebarFooterBar: View {
    let isDark: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .medium))
            Text(verbatim: "New tab")
                .font(.system(size: 14))
            Spacer()
            Text(verbatim: "⌘T")
                .font(.system(size: 13))
                .foregroundStyle(SurfacePalette.faintText(dark: isDark))
            Image(systemName: "rectangle.split.2x1")
                .font(.system(size: 13))
            Image(systemName: "arrow.down.to.line")
                .font(.system(size: 13))
        }
        .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
        .padding(.horizontal, 8)
        .frame(height: 32)
    }
}

/// Renders Plume's clear start page content over one surface option, matching `Design/01` and `02`.
struct StartPageSampleView: View {
    @Environment(\.usesReadableTint) private var usesReadableTint

    /// Start-page surface option being rendered.
    let option: StartPageSurfaceOption
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool
    /// Compact card mode for the side-by-side grid, or full scale for full-window preview.
    let compact: Bool
    /// Corner radius for the surface container.
    let cornerRadius: CGFloat

    var body: some View {
        StartPageSurface(
            option: option, isDark: isDark, reduceTransparency: reduceTransparency, cornerRadius: cornerRadius
        ) {
            VStack(spacing: 0) {
                Spacer(minLength: compact ? 14 : 40)
                StartPageTitle(isDark: isDark, compact: compact)
                StartPageSearchPill(isDark: isDark, solid: reduceTransparency || usesReadableTint, compact: compact)
                    .padding(.top, compact ? 16 : 30)
                StartPageShelf(isDark: isDark, reduceTransparency: reduceTransparency, compact: compact)
                    .padding(.top, compact ? 14 : 26)
                Spacer(minLength: compact ? 10 : 40)
                if compact {
                    StartPageCaption(
                        title: option.title, note: option.apiNote, isDark: isDark,
                        reduceTransparency: reduceTransparency
                    )
                    .padding(.bottom, 10)
                }
            }
            .padding(.horizontal, compact ? 16 : 36)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(option.title) start page sample"))
            .accessibilityAddTraits(.isImage)
        }
        .overlay {
            if cornerRadius > 0 && (reduceTransparency || (option != .swiftUIGlassClear && option != .appKitGlassClear))
            {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(SurfacePalette.edgeBorder(dark: isDark).opacity(0.6), lineWidth: 1)
            }
        }
    }
}

/// The space's name and the date.
private struct StartPageTitle: View {
    let isDark: Bool
    let compact: Bool

    var body: some View {
        VStack(spacing: compact ? 6 : 12) {
            Text(verbatim: "Personal")
                .font(.system(size: compact ? 34 : 62, weight: .bold))
                .tracking(compact ? -1.2 : -2.5)
            Text(verbatim: "Wednesday, 16 December")
                .font(.system(size: compact ? 12 : 16, weight: .medium))
        }
        .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
    }
}

/// The search field's pill.
private struct StartPageSearchPill: View {
    let isDark: Bool
    // The design's translucent fill reduces contrast even over the stronger tint.
    let solid: Bool
    let compact: Bool

    var body: some View {
        HStack(spacing: compact ? 8 : 14) {
            Image(systemName: "magnifyingglass")
            Text(verbatim: "Search Google or enter address").lineLimit(1)
            Spacer()
            Text(verbatim: "⌘T").font(.system(size: compact ? 11 : 14))
        }
        .font(.system(size: compact ? 12 : 17))
        .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
        .padding(.horizontal, compact ? 14 : 22)
        .frame(height: compact ? 36 : 56)
        .frame(maxWidth: compact ? 320 : 748)
        .background(
            SurfacePalette.startPageControlFill(dark: isDark, solid: solid), in: .capsule
        )
        .overlay { Capsule().strokeBorder(SurfacePalette.edgeBorder(dark: isDark), lineWidth: 1) }
    }
}

/// The shelf as it stands with the pointer in the middle of "Maps".
///
/// The sides come from the design's own formula. Step 1.4 makes them follow the pointer.
private struct StartPageShelf: View {
    let isDark: Bool
    let reduceTransparency: Bool
    let compact: Bool

    private static let icons: [SurfaceShelfIcon] = [
        .init(id: "mail", symbol: "envelope.fill", color: Color(red: 0.24, green: 0.50, blue: 0.85), side: 62),
        .init(id: "cal", symbol: "calendar", color: Color(red: 0.85, green: 0.33, blue: 0.29), side: 64),
        .init(id: "music", symbol: "music.note", color: Color(red: 0.76, green: 0.25, blue: 0.49), side: 90),
        .init(id: "maps", symbol: "mappin.and.ellipse", color: Color(red: 0.18, green: 0.56, blue: 0.51), side: 108),
        .init(id: "stays", symbol: "house.fill", color: Color(red: 0.54, green: 0.35, blue: 0.24), side: 90),
        .init(id: "trains", symbol: "tram.fill", color: Color(red: 0.24, green: 0.43, blue: 0.54), side: 64),
        .init(id: "film", symbol: "film", color: Color(red: 0.42, green: 0.38, blue: 0.35), side: 62),
        .init(id: "rye", symbol: "sun.max.fill", color: Color(red: 0.66, green: 0.45, blue: 0.17), side: 62),
    ]

    var body: some View {
        HStack(alignment: .bottom, spacing: compact ? 8 : 14) {
            ForEach(Self.icons) { icon in
                StartPageShelfTile(icon: icon, side: compact ? (icon.id == "maps" ? 42 : 30) : icon.side)
                    .overlay(alignment: .top) {
                        if !compact && icon.id == "maps" {
                            HStack(spacing: 8) {
                                Text(verbatim: "Maps").font(.system(size: 16, weight: .semibold))
                                Text(verbatim: "⌘4").font(.system(size: 14, weight: .medium))
                            }
                            .fixedSize()
                            .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
                            // No height, so the label grows upward from the icon's edge, 10 points above it.
                            .frame(height: 0, alignment: .bottom)
                            .offset(y: -10)
                        }
                    }
            }
        }
        .padding(.horizontal, compact ? 14 : 18)
        .padding(.bottom, compact ? 10 : 21)
        .frame(height: compact ? 52 : 176, alignment: .bottom)
        .background(alignment: .bottom) {
            // The plate stays 100 points tall, so the large icons rise above it.
            RoundedRectangle(cornerRadius: compact ? 18 : 30)
                .fill(SurfacePalette.startPageControlFill(dark: isDark, solid: reduceTransparency))
                .strokeBorder(SurfacePalette.edgeBorder(dark: isDark), lineWidth: 1)
                .frame(height: compact ? 52 : 100)
        }
    }
}

/// One icon on the shelf, with the design's light upper edge and shadow.
private struct StartPageShelfTile: View {
    let icon: SurfaceShelfIcon
    let side: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.28)
        Image(systemName: icon.symbol)
            .font(.system(size: side * 0.42, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background {
                shape.fill(icon.color.shadow(.inner(color: .white.opacity(0.35), radius: 0, y: 1)))
                    .shadow(color: .black.opacity(0.24), radius: 10, y: 8)
            }
    }
}

/// The option's name and API under a small sample.
private struct StartPageCaption: View {
    let title: String
    let note: String
    let isDark: Bool
    let reduceTransparency: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SurfacePalette.primaryText(dark: isDark))
            Text(verbatim: note)
                .font(.system(size: 10))
                .foregroundStyle(SurfacePalette.secondaryText(dark: isDark))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            SurfacePalette.solidSidebar(dark: isDark).opacity(reduceTransparency ? 1.0 : 0.78), in: .capsule)
    }
}

/// One sample icon on the start page's shelf.
private struct SurfaceShelfIcon: Identifiable {
    let id: String
    let symbol: String
    let color: Color
    let side: CGFloat
}

/// Stand-in article pane matching `Design/07` and `08` for full-window sidebar comparison.
struct ArticleSamplePane: View {
    /// Whether dark mode is active.
    let isDark: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color(red: 42 / 255, green: 59 / 255, blue: 66 / 255)
                Ellipse()
                    .fill(Color(red: 31 / 255, green: 127 / 255, blue: 134 / 255))
                    .frame(width: 660, height: 170)
                Ellipse()
                    .fill(Color(red: 55 / 255, green: 163 / 255, blue: 164 / 255))
                    .frame(width: 440, height: 100)
                Image(systemName: "star.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(Color(red: 234 / 255, green: 122 / 255, blue: 82 / 255))
                    .offset(x: 150, y: -10)
            }
            .frame(height: 252)
            .clipped()

            VStack(alignment: .leading, spacing: 16) {
                Text(verbatim: "Winter in the tide pools")
                    .font(.system(size: 44, weight: .bold))
                    .tracking(-1.1)
                Text(verbatim: "When the storms arrive, the smallest animals on the shore hold on and wait.")
                    .font(.system(size: 20))
                    .foregroundStyle(
                        isDark ? Color(red: 0.66, green: 0.74, blue: 0.75) : Color(red: 0.29, green: 0.38, blue: 0.40))
                Text(
                    verbatim:
                        "Cold water carries more oxygen, so a winter pool can be busier than a summer one. Anemones fold in at low tide and open again as soon as the first wave reaches them."
                )
                .font(.system(size: 17))
                .lineSpacing(7)
                Text(
                    verbatim:
                        "Look under the ledges first. Sea stars gather where the surge is weakest, often two or three to a crack, and stay there until the swell drops."
                )
                .font(.system(size: 17))
                .lineSpacing(7)
                Text(verbatim: "Go an hour before low water")
                    .font(.system(size: 22, weight: .bold))
                    .padding(.top, 8)
                Text(
                    verbatim:
                        "You want the sea still leaving while you explore. Walk the outer rocks first, work your way back toward the beach, and keep the waves in view the whole time."
                )
                .font(.system(size: 17))
                .lineSpacing(7)
            }
            .foregroundStyle(
                isDark ? Color(red: 0.92, green: 0.95, blue: 0.95) : Color(red: 0.07, green: 0.15, blue: 0.17)
            )
            .padding(.horizontal, 56)
            .padding(.vertical, 40)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(isDark ? Color(red: 15 / 255, green: 26 / 255, blue: 29 / 255) : .white)
        }
    }
}
