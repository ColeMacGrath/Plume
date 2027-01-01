import SwiftUI

/// A delayed glance at the ordinary tab under the pointer, with a button that closes it.
///
/// The card waits a moment after the pointer leaves the tab, so the button can be reached.
struct TabHover: View {
    /// The row's identity and placement, without a copy of its address.
    nonisolated struct Row {
        /// The destination in this window.
        let id: UUID
        /// The visible row in sidebar coordinates.
        let bounds: Anchor<CGRect>
    }

    /// Delivers the hovered row to a single overlay outside the scrolling list.
    nonisolated enum Target: PreferenceKey {
        static var defaultValue: Row? { nil }

        static func reduce(value: inout Row?, nextValue: () -> Row?) {
            if let row = nextValue() { value = row }
        }
    }

    /// How long the card stays while the pointer travels to it.
    static let grace = Duration.milliseconds(200)
    /// How long the pointer rests on a tab before its card appears.
    static let rest = Duration.milliseconds(400)
    /// How long it rests on another tab before that one takes over the card.
    ///
    /// Crossing other pins on the way to the card doesn’t change it.
    static let change = Duration.milliseconds(250)

    /// The tab list in the active window.
    let model: TabsModel
    /// The row under the pointer.
    let target: Row?
    /// Where the sidebar ends, so the card never covers the pins beside the pointer.
    var edge: CGFloat = 0
    /// Closes the page of a tab, while a pin keeps its place.
    let close: (UUID) -> Void
    /// Tells the window when a card opens or closes.
    var onOpen: (Bool) -> Void = { _ in }
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var shown: Row?
    @State private var over = false

    private struct Pointer: Equatable {
        let row: UUID?
        let over: Bool
    }

    var body: some View {
        // Selecting the tab can remove its card before the pointer's grace period ends.
        let tab = shown.flatMap { model.hoverTab($0.id) }
        GeometryReader { area in
            if let row = shown, let tab, let site = tab.address?.authority {
                TabPicture(tabs: model, tab: tab, sidebar: true) { picture in
                    let height = Theme.header + (picture == nil ? 0 : Theme.tabPreview.height)
                    let reach = height / 2 + Theme.space
                    let anchor = area[target?.id == row.id ? target?.bounds ?? row.bounds : row.bounds]
                    let y = max(reach, min(area.size.height - reach, anchor.midY))
                    if anchor.midY >= 0 && anchor.midY <= area.size.height {
                        card(tab, site: site, picture: picture)
                            .onHover { over = $0 }
                            .onDisappear { over = false }
                            .position(
                                x: max(anchor.maxX, edge - Theme.inset) + Theme.outer + Theme.tabPreview.width / 2,
                                y: y
                            )
                            .privacySensitive()
                            .transition(OpacityTransition().combined(with: ScaleTransition(0.97, anchor: .leading)))
                    }
                }
                .id(row.id)
            }
        }
        .task(id: Pointer(row: target?.id, over: over)) {
            let next = target
            guard !over, next?.id != shown?.id else { return }
            let wait = next == nil ? Self.grace : shown == nil ? Self.rest : Self.change
            do { try await Task.sleep(for: wait) } catch { return }
            show(next)
        }
        .onChange(of: tab != nil) { _, open in onOpen(open) }
        .onDisappear { onOpen(false) }
    }

    private func show(_ row: Row?) {
        withAnimation(still ? nil : .smooth(duration: Theme.questionFade)) { shown = row }
    }

    private func card(_ tab: Tab, site: String, picture: PlatformImage?) -> some View {
        let badge = model.decoration(for: tab.id)
        let shape = RoundedRectangle(cornerRadius: Theme.windowRadius)
        let caption = tab.pinCaption ?? PageDecoration.caption(title: badge.title, site: site)
        let closed = tab.state == .closed
        return VStack(spacing: 0) {
            HStack(spacing: Theme.inset) {
                // VoiceOver already reads both from the tab itself.
                HStack(spacing: Theme.inset) {
                    TabIcon(badge: badge, site: site, pinTitle: tab.pinCaption, artwork: tab.artwork)
                    VStack(alignment: .leading, spacing: Theme.compact) {
                        Text(verbatim: caption).font(Theme.body.bold())
                        Text(verbatim: site)
                            .font(.caption)
                            .foregroundStyle(theme.muted)
                            .truncationMode(.head)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .accessibilityHidden(true)
            }
            .padding(.leading, Theme.group)
            .padding(.trailing, closed ? Theme.group : Theme.control + 2 * Theme.gap)
            .frame(height: Theme.header)
            if let picture {
                Image(platform: picture)
                    .resizable().scaledToFill()
                    .frame(width: Theme.tabPreview.width, height: Theme.tabPreview.height, alignment: .topLeading)
                    .clipped()
                    .accessibilityHidden(true)
            }
        }
        .frame(width: Theme.tabPreview.width)
        .foregroundStyle(theme.ink)
        .background(solid || theme.increased ? theme.surface : .clear)
        .clipShape(shape)
        .glassEffect(solid || theme.increased ? .identity : .regular.tint(theme.tint), in: shape)
        .overlay { shape.strokeBorder(theme.divider, lineWidth: Theme.rule).allowsHitTesting(false) }
        .shadow(color: theme.shadow, radius: Theme.space, y: Theme.compact)
        // The whole card counts as under the pointer.
        .background { Color.clear.contentShape(shape) }
        // The card's shape would also become the button's for VoiceOver and Voice Control if the button were inside it.
        .overlay(alignment: .topTrailing) {
            if !closed {
                Button("Close tab", systemImage: "xmark") {
                    shown = nil
                    over = false
                    close(tab.id)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(QuietButtonStyle())
                .foregroundStyle(theme.ink)
                .help("Close tab")
                .accessibilityHint(Text(verbatim: caption))
                .accessibilityIdentifier("hover-close")
                .padding(.trailing, Theme.gap)
                .frame(height: Theme.header)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: caption))
    }
}
