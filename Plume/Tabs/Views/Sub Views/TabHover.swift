import SwiftUI

/// A delayed, noninteractive glance at the ordinary tab under the pointer.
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

    /// The tab list in the active window.
    let model: TabsModel
    /// The row whose pointer is resting.
    let row: Row
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var visible = false

    var body: some View {
        GeometryReader { area in
            if visible, let tab = model.hoverTab(row.id), let site = tab.address?.authority {
                let badge = model.decoration(for: row.id)
                TabPicture(tabs: model, tab: tab, sidebar: true) { picture in
                    let shape = RoundedRectangle(cornerRadius: Theme.windowRadius)
                    let height = Theme.header + (picture == nil ? 0 : Theme.tabPreview.height)
                    let edge = height / 2 + Theme.space
                    let anchor = area[row.bounds]
                    let y = max(edge, min(area.size.height - edge, anchor.midY))
                    if anchor.midY >= 0 && anchor.midY <= area.size.height {
                        VStack(spacing: 0) {
                            HStack(spacing: Theme.inset) {
                                TabIcon(badge: badge, site: site, pinTitle: tab.pinCaption, artwork: tab.artwork)
                                VStack(alignment: .leading, spacing: Theme.compact) {
                                    Text(
                                        verbatim: tab.pinCaption
                                            ?? PageDecoration.caption(title: badge.title, site: site)
                                    )
                                    .font(Theme.body.bold())
                                    Text(verbatim: site)
                                        .font(.caption)
                                        .foregroundStyle(theme.muted)
                                        .truncationMode(.head)
                                }
                                .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, Theme.group)
                            .frame(height: Theme.header)
                            if let picture {
                                Image(nsImage: picture)
                                    .resizable().scaledToFill()
                                    .frame(
                                        width: Theme.tabPreview.width, height: Theme.tabPreview.height,
                                        alignment: .topLeading
                                    )
                                    .clipped()
                            }
                        }
                        .frame(width: Theme.tabPreview.width)
                        .foregroundStyle(theme.ink)
                        .background(solid || theme.increased ? theme.surface : .clear)
                        .clipShape(shape)
                        .glassEffect(solid || theme.increased ? .identity : .regular.tint(theme.tint), in: shape)
                        .overlay { shape.strokeBorder(theme.divider, lineWidth: Theme.rule) }
                        .shadow(color: theme.shadow, radius: Theme.space, y: Theme.compact)
                        .position(x: anchor.maxX + Theme.outer + Theme.tabPreview.width / 2, y: y)
                        .privacySensitive()
                        .transition(.opacity)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: row.id) {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(still ? nil : .smooth(duration: Theme.questionFade)) { visible = true }
        }
    }
}
