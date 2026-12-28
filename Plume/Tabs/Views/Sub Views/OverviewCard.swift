import SwiftUI

/// A read-only window onto a tab's saved image or local identity.
struct OverviewCard: View {
    /// The tab at this position.
    let tab: Tab
    /// Position within this window.
    let index: Int
    /// A safe, temporary thumbnail.
    let picture: PlatformImage?
    /// The ordinary tab label, absent in private browsing.
    let badge: PageDecoration?
    /// Whether the keyboard cursor is here.
    let highlighted: Bool
    /// Progress toward the compact card.
    let progress: CGFloat
    /// Opens this card.
    let choose: () -> Void
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let site = tab.address?.authority
        let label =
            badge == nil
            ? String(localized: "Private tab \(index + 1)")
            : (tab.pinCaption ?? badge?.title ?? site ?? String(localized: "Start page"))
        let shape = RoundedRectangle(cornerRadius: Theme.group * progress)
        Button(action: choose) {
            ZStack(alignment: .bottomLeading) {
                theme.field
                if badge != nil, let picture {
                    GeometryReader { bounds in
                        Image(picture: picture).resizable().aspectRatio(contentMode: .fill)
                            .frame(width: bounds.size.width, height: bounds.size.height, alignment: .topLeading)
                            .accessibilityHidden(true)
                    }
                } else {
                    VStack(spacing: Theme.gap) {
                        if let badge {
                            TabIcon(badge: badge, site: site, pinTitle: tab.pinCaption, artwork: tab.artwork)
                                .scaleEffect(1.6)
                            if let site {
                                Text(verbatim: site).font(.caption).lineLimit(1).truncationMode(.middle)
                                    .foregroundStyle(theme.muted).padding(.top, Theme.inset)
                            }
                        } else {
                            Image(systemName: "theatermasks.fill").font(.title).accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, Theme.inset)
                    .padding(.bottom, Theme.row)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HStack(spacing: Theme.gap) {
                    if tab.pinned { Image(systemName: "pin.fill").font(.caption) }
                    Text(verbatim: label).lineLimit(1).font(Theme.body.weight(.medium))
                    Spacer(minLength: 0)
                    if tab.state == .asleep { Image(systemName: "moon").font(.caption) }
                }
                .padding(Theme.inset)
                .background(theme.surface)
                .opacity(progress)
            }
            .foregroundStyle(theme.ink)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    highlighted ? theme.accent : theme.divider,
                    lineWidth: highlighted ? 3 : 1
                ).opacity(progress)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Tab \(index + 1), \(label)"))
        .accessibilityIdentifier(badge == nil ? "private-card-\(index + 1)" : "overview-card-\(index + 1)")
        .accessibilityAddTraits(highlighted ? .isSelected : [])
        .privacySensitive()
    }
}
