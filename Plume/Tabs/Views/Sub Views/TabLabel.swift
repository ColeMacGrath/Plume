import SwiftUI

/// The icon, name and states of a destination with a line of its own.
///
/// ``TabRow`` owns the commands, the drag and the name that VoiceOver reads.
struct TabLabel: View {
    /// The destination.
    let tab: Tab
    /// Its separately observed label and site image.
    let badge: PageDecoration
    /// The name to show, which is never evidence of the site’s identity.
    let caption: String
    /// Whether its page is on screen.
    let selected: Bool
    /// The side of a split group, or nil outside one.
    let left: Bool?
    /// Whether the page watches for notifications.
    let watching: Bool
    /// The page’s call, if it has one.
    let call: PageNavigation?
    @Environment(\.plumeTheme) private var theme
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let closed = tab.state == .closed
        HStack(spacing: Theme.tabRadius) {
            if tab.transient {
                Image(systemName: tab.localFile ? "doc.richtext" : "puzzlepiece.extension")
                    .frame(width: Theme.icon, height: Theme.icon)
                    .accessibilityHidden(true)
            } else {
                TabIcon(badge: badge, site: tab.address?.authority, pinTitle: tab.pinCaption, artwork: tab.artwork)
                    .grayscale(closed ? 1 : 0)
                    .opacity(closed ? theme.inactiveOpacity : 1)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: caption)
                    .font(Theme.body.weight(selected ? .medium : .regular))
                    .foregroundStyle(closed ? theme.inactive : theme.ink)
                if let call {
                    HStack(spacing: Theme.compact) {
                        Text("On a call").font(.caption.weight(.medium))
                        CallDevices(call: call)
                    }
                    .foregroundStyle(theme.accent)
                }
            }
            // The largest sizes would leave only a few letters on one line.
            .lineLimit(textSize.isAccessibilitySize ? 2 : 1)
            .truncationMode(.tail)
            Spacer(minLength: 0)
            if let left {
                if tab.pinned {
                    Image(systemName: "pin.fill").font(.caption2).foregroundStyle(theme.muted)
                        .accessibilityHidden(true)
                }
                Image(systemName: left ? "rectangle.lefthalf.filled" : "rectangle.righthalf.filled")
                    .foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
            }
            if watching {
                Image(systemName: "bell.fill").foregroundStyle(theme.accent).accessibilityHidden(true)
            }
        }
        .padding(.leading, left != nil || tab.parent == nil || tab.pinned ? 0 : Theme.indent)
        .frame(minHeight: call == nil ? Theme.tab : Theme.callTab)
        .contentShape(Rectangle())
    }
}

#if DEBUG
    #Preview {
        TabLabel(
            tab: Tab(), badge: PageDecoration(), caption: "Winter in the tide pools", selected: true, left: nil,
            watching: true, call: nil
        )
        .frame(width: Theme.sidebar)
    }
#endif
