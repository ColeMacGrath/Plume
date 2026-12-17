import SwiftUI

/// The place for the page: the start page, the live page over it, and the sheet on top while it flies.
struct GenieStage: View {
    /// The experiment it shows.
    let model: GenieModel

    var body: some View {
        let shelf = GenieShelf(count: GenieSite.all.count, magnified: model.magnified, size: model.size)
        // An overlay never changes the size of what it lies on, so the sheet, which has a fixed size, can't push the window larger.
        Color.clear
            .onGeometryChange(for: CGSize.self, of: \.size) { model.size = $0 }
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    GenieStartPage(shelf: shelf) { model.open(GenieSite.all[$0]) }
                        // Covered icons can't be reached: not with the pointer, the keyboard or VoiceOver.
                        .disabled(model.phase != .start && model.phase != .closing)
                        .accessibilityHidden(model.phase != .start && model.phase != .closing)
                    LabWebView(webView: model.webView)
                        .opacity(model.pageOpacity)
                        // Clicks only reach the page once the sheet is gone, so nobody clicks on something they can't see.
                        .allowsHitTesting(model.phase == .open)
                        .accessibilityHidden(model.phase != .open)
                    GenieSheet(model: model, icon: shelf.icons[model.magnified])
                }
            }
            .clipped()
    }
}

/// A still copy of the start page's layout, so the sheet has something to come from.
struct GenieStartPage: View {
    /// Where the icons are.
    let shelf: GenieShelf
    /// Opens the site at a position.
    let open: (Int) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            GenieBackdrop()
            GenieStartHeader()
                .frame(width: GenieShelf.width, height: GenieShelf.height, alignment: .top)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            RoundedRectangle(cornerRadius: 30)
                .fill(.primary.opacity(0.12))
                .strokeBorder(.primary.opacity(0.2))
                .frame(width: shelf.plate.width, height: shelf.plate.height)
                .offset(x: shelf.plate.minX, y: shelf.plate.minY)
            ForEach(GenieSite.all.enumerated(), id: \.element.id) { index, site in
                Button {
                    open(index)
                } label: {
                    GenieIcon(site: site, side: shelf.icons[index].width)
                }
                .buttonStyle(GenieIconStyle())
                .accessibilityLabel(Text(verbatim: site.title))
                .offset(x: shelf.icons[index].minX, y: shelf.icons[index].minY)
            }
        }
    }
}

/// The space title, date, and search bar above the shelf on the start page.
struct GenieStartHeader: View {
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var ink: Color { isDark ? .white : Color(red: 13 / 255, green: 34 / 255, blue: 41 / 255) }
    private var pillFill: Color { ink.opacity(isDark ? 0.11 : 0.07) }
    private var pillEdge: Color { Color.white.opacity(isDark ? 0.28 : 0.85) }

    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: "Personal").font(.system(size: 62, weight: .bold)).tracking(-2.5).frame(height: 62)
            Text(verbatim: "Wednesday, 16 December").font(.system(size: 16, weight: .medium)).frame(height: 19)
                .padding(.top, 12)
            HStack(spacing: 14) {
                Image(systemName: "magnifyingglass")
                Text(verbatim: "Search Google or enter address")
                Spacer()
                Text(verbatim: "⌘T").font(.system(size: 14))
            }
            .font(.system(size: 17))
            .padding(.horizontal, 22)
            .frame(height: 56)
            .background(pillFill, in: .capsule)
            .overlay { Capsule().strokeBorder(pillEdge, lineWidth: 1) }
            .padding(.top, 30)
        }
        .foregroundStyle(ink)
    }
}

/// A button that is only its icon, and looks the same while it can't be pressed.
///
/// The plain style would dim the whole shelf at the start of every flight.
struct GenieIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.brightness(configuration.isPressed ? -0.15 : 0)
    }
}

/// Soft colors close to the wallpaper in the approved pictures.
///
/// The real window shows the desktop: that is step 1.3.
struct GenieBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark: [Color] = [
            Color(red: 0.02, green: 0.07, blue: 0.1), Color(red: 0.04, green: 0.2, blue: 0.25),
            Color(red: 0.45, green: 0.25, blue: 0.2),
            Color(red: 0.03, green: 0.12, blue: 0.17), Color(red: 0.05, green: 0.25, blue: 0.3),
            Color(red: 0.06, green: 0.3, blue: 0.34),
            Color(red: 0.01, green: 0.04, blue: 0.08), Color(red: 0.5, green: 0.3, blue: 0.24),
            Color(red: 0.12, green: 0.36, blue: 0.38),
        ]
        let light: [Color] = [
            Color(red: 0.86, green: 0.93, blue: 0.94), Color(red: 0.7, green: 0.86, blue: 0.88),
            Color(red: 0.97, green: 0.8, blue: 0.72),
            Color(red: 0.8, green: 0.9, blue: 0.92), Color(red: 0.74, green: 0.88, blue: 0.9),
            Color(red: 0.66, green: 0.84, blue: 0.86),
            Color(red: 0.92, green: 0.95, blue: 0.95), Color(red: 0.96, green: 0.83, blue: 0.76),
            Color(red: 0.72, green: 0.87, blue: 0.88),
        ]
        MeshGradient(
            width: 3, height: 3,
            points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.45, 0.55], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
            colors: scheme == .dark ? dark : light)
    }
}
