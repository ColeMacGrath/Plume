import SwiftUI

/// The glass plate, magnified icons, open-tab dots, and floating site label for one frame.
struct ShelfIcons: View {
    @Environment(\.colorScheme) private var colorScheme

    /// Positions and sizes of every icon and the glass plate.
    let layout: ShelfLayout
    /// Sites shown in the same order as the layout's icons.
    let sites: [GenieSite]
    /// Maximum side length at which icons are rasterized before scaling down, in points.
    let largest: Double
    /// Opacity of the floating site name above the active icon, from 0 to 1.
    let nameOpacity: Double
    /// Index of the icon currently being pressed.
    ///
    /// This value is `nil` when no icon is pressed.
    let pressed: Int?
    /// Index of the icon currently focused by the keyboard.
    ///
    /// This value is `nil` when no icon has keyboard focus.
    let chosen: Int?
    /// Action called when an icon is activated through accessibility.
    let open: (Int) -> Void

    private var isDark: Bool { colorScheme == .dark }
    private var ink: Color { isDark ? .white : Color(red: 13 / 255, green: 34 / 255, blue: 41 / 255) }
    private var plateFill: Color { ink.opacity(isDark ? 0.11 : 0.07) }
    private var plateEdge: Color { Color.white.opacity(isDark ? 0.28 : 0.85) }

    var body: some View {
        let safeLargest = largest.isFinite && largest > 0 ? largest : 1
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 30)
                .fill(plateFill)
                .strokeBorder(plateEdge, lineWidth: 1)
                .frame(width: layout.plateWidth, height: ShelfRow.plateHeight)
                .offset(x: layout.plateLeft)
            ForEach(sites.enumerated(), id: \.element.id) { index, site in
                if layout.icons.indices.contains(index) {
                    let icon = layout.icons[index]
                    ShelfIcon(site: site, side: safeLargest, isPressed: pressed == index)
                        // Rasterize each icon once at its maximum size and scale down so fast sweeps stay smooth.
                        .scaleEffect(icon.side / safeLargest, anchor: .bottomLeading)
                        // Match the layout and VoiceOver box to the scaled icon size so neighboring icons never overlap.
                        .frame(width: icon.side, height: icon.side, alignment: .bottomLeading)
                        .shadow(color: .black.opacity(0.24), radius: 10, y: 8)
                        .offset(x: icon.left, y: -ShelfRow.floor)
                        .accessibilityElement()
                        .accessibilityLabel(Text(verbatim: site.title))
                        .accessibilityValue(Text(verbatim: site.isOpen ? "Open" : ""))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { open(index) }
                    if chosen == index {
                        // Drawn outside scaleEffect so the focus ring keeps a constant 3 pt stroke even under Reduce Motion.
                        RoundedRectangle(cornerRadius: icon.side * 0.28 + 4, style: .circular)
                            .stroke(.tint, lineWidth: 3)
                            .frame(width: icon.side + 8, height: icon.side + 8)
                            .offset(x: icon.left - 4, y: -(ShelfRow.floor - 4))
                            .accessibilityHidden(true)
                    }
                    if site.isOpen {
                        Circle()
                            .fill(ink)
                            .frame(width: 5, height: 5)
                            .offset(x: icon.center - 2.5, y: -9)
                            .accessibilityHidden(true)
                    }
                }
            }
            if let pointed = layout.pointed, sites.indices.contains(pointed), layout.icons.indices.contains(pointed) {
                let icon = layout.icons[pointed]
                let labelBase = max(ShelfRow.floor + icon.side, ShelfRow.plateHeight)
                ShelfName(title: sites[pointed].title, number: pointed + 1, ink: ink)
                    .frame(height: 0, alignment: .bottom)
                    .position(x: icon.center, y: ShelfRow.size.height - labelBase - 10)
                    .opacity(nameOpacity)
            }
        }
        .frame(width: ShelfRow.size.width, height: ShelfRow.size.height, alignment: .bottomLeading)
    }
}

/// One shelf icon drawn at its maximum size with a top inner highlight.
struct ShelfIcon: View {
    /// Sample site represented by this icon.
    let site: GenieSite
    /// Length of the icon's side in points.
    let side: Double
    /// Whether the pointer is pressing down on this icon.
    let isPressed: Bool

    var body: some View {
        GenieIcon(site: site, side: side, hasTopHighlight: true)
            .brightness(isPressed ? -0.15 : 0)
    }
}

/// Floating site title and keyboard shortcut label shown above the active shelf icon.
struct ShelfName: View {
    /// Title of the pointed or focused site.
    let title: String
    /// One-based slot number on the shelf.
    let number: Int
    /// Primary ink color matching dark or light mode.
    let ink: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: title).font(.system(size: 16, weight: .semibold))
            Text(verbatim: "⌘\(number)").font(.system(size: 14, weight: .medium))
        }
        .foregroundStyle(ink)
        .fixedSize()
        .accessibilityHidden(true)
    }
}
