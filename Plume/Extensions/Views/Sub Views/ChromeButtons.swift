import SwiftUI

/// Opens the Chrome extensions that work on the visible Chromium page.
struct ChromeButtons: View {
    /// The app’s installer.
    let store: ChromeStore
    /// The visible page.
    let page: PageNavigation
    /// How many permission icons stand in the same row.
    var indicators = 0
    /// Whether the sidebar is narrower than its standard width.
    var narrow = false
    /// Opens an extension’s popup, or tells it about the click when it has none.
    let open: (ChromeExtension) -> Void
    /// Selects Extensions in the app’s Settings window.
    let manage: () -> Void
    @State private var icons: [String: CGImage] = [:]

    /// The most buttons beside the puzzle piece.
    ///
    /// At the standard width a second button would push Forward under the sidebar button, which takes its
    /// clicks, and a permission icon needs the same space. The puzzle menu always lists every extension.
    ///
    /// - Parameter indicators: How many permission icons stand in the same row.
    /// - Returns: The number of buttons that still fit.
    static func room(beside indicators: Int) -> Int { indicators == 0 ? 1 : 0 }

    var body: some View {
        let items = store.items.filter(\.choice.enabled)
        if store.items.isEmpty {
            Button("Extensions", systemImage: "puzzlepiece.extension") { manage() }
                .help("Extensions")
        } else {
            ForEach(items.filter(\.choice.pinned).prefix(narrow ? 0 : Self.room(beside: indicators))) { item in
                ChromeButton(item: item, page: page, open: open)
                    .contextMenu {
                        Button("Hide from Sidebar") { store.setPinned(item.id, false) }
                        Button("Manage Extensions…") { manage() }
                    }
            }
            Menu {
                ForEach(items) { item in
                    let button = ChromeTabs.shared.button(item.current, on: page)
                    Button {
                        open(item.current)
                    } label: {
                        if let icon = icons[item.id] {
                            Image(decorative: icon, scale: 2)
                        } else {
                            Image(systemName: "puzzlepiece.extension")
                        }
                        Text(verbatim: item.details.name)
                        if !button.badge.isEmpty { Text(verbatim: button.badge) }
                    }
                    .disabled(!button.enabled)
                }
                Divider()
                Button("Manage Extensions…") { manage() }
            } label: {
                Label("Extensions", systemImage: "puzzlepiece.extension")
            }
            .menuStyle(.button).buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Extensions")
            .task(id: store.items.map(\.icon)) {
                for item in store.items {
                    guard let data = item.icon, let image = await IsolatedImage.preview.image(data) else { continue }
                    icons[item.id] = image.fitted(to: Int(Theme.icon) * 2)
                }
            }
        }
    }
}

extension CGImage {
    /// Draws a smaller copy, because a menu shows images at their own size.
    ///
    /// - Parameter side: The longest side, in pixels.
    /// - Returns: The copy, or nil when there is no memory for it.
    fileprivate func fitted(to side: Int) -> CGImage? {
        let scale = min(CGFloat(side) / CGFloat(width), CGFloat(side) / CGFloat(height))
        let size = CGSize(width: CGFloat(width) * scale, height: CGFloat(height) * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = unsafe CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        let origin = CGPoint(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2)
        context.draw(self, in: CGRect(origin: origin, size: size))
        return context.makeImage()
    }
}
