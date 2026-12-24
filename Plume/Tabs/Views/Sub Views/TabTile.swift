import SwiftUI

/// The picture of a destination without room for its name.
///
/// ``TabRow`` owns the commands, the drag and the name that VoiceOver reads.
struct TabTile: View {
    /// The destination.
    let tab: Tab
    /// Its separately observed label and site image.
    let badge: PageDecoration
    /// Whether the tile stands in the rail.
    let rail: Bool
    /// Whether its page is on screen.
    let selected: Bool
    /// Whether the pointer is over it.
    let hovering: Bool
    /// Whether the page watches for notifications.
    let watching: Bool
    /// Whether the page has a call.
    let calling: Bool
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private var fill: Color {
        selected ? theme.selected : hovering ? theme.hover : rail || !tab.pinned ? .clear : theme.tileFill
    }

    var body: some View {
        let closed = tab.state == .closed
        let shape = RoundedRectangle(cornerRadius: rail ? Theme.space : Theme.tileRadius)
        ZStack {
            if tab.transient {
                Image(systemName: tab.localFile ? "doc.richtext" : "puzzlepiece.extension")
                    .font(.system(size: Theme.icon))
                    .foregroundStyle(theme.ink)
            } else {
                TabIcon(
                    badge: badge, site: tab.address?.authority, pinTitle: tab.pinCaption, artwork: tab.artwork,
                    side: Theme.tileIcon
                )
                .grayscale(closed ? 1 : 0)
                .opacity(closed ? theme.inactiveOpacity : 1)
            }
        }
        .scaleEffect(hovering && !still ? 1.08 : 1)
        .frame(maxWidth: rail ? Theme.railTile.width : .infinity)
        .frame(height: rail ? Theme.railTile.height : Theme.tile)
        .background(fill, in: shape)
        .overlay {
            // The rail shows bare icons, so only more contrast adds an outline there.
            if selected, !rail || theme.increased {
                shape.strokeBorder(theme.accent, lineWidth: Theme.ring)
            } else if !rail {
                shape.strokeBorder(theme.increased ? theme.divider : theme.tileFill, lineWidth: Theme.rule)
            }
        }
        .overlay(alignment: rail ? .leading : .bottom) {
            // Color tells an open pin from a closed one. The dot is for people who asked not to depend on color.
            if differentiate, tab.pinned, !closed, !selected {
                Circle().fill(theme.ink).frame(width: Theme.dot, height: Theme.dot)
                    .offset(x: rail ? -Theme.dot * 2 : 0, y: rail ? 0 : -Theme.dot)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .topTrailing) {
            if calling {
                // End call stands right below, so this only marks which tab it belongs to.
                Circle().fill(theme.accent).frame(width: Theme.inset, height: Theme.inset)
                    .offset(x: -Theme.status, y: Theme.hair)
                    .transition(.opacity)
            } else if watching {
                Image(systemName: "bell.fill")
                    .font(.system(size: Theme.gap, weight: .bold))
                    .foregroundStyle(theme.surface)
                    .frame(width: Theme.group, height: Theme.group)
                    .background(theme.accent, in: Circle())
                    .offset(x: Theme.hair, y: -Theme.hair)
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .animation(still ? nil : .spring(duration: Theme.fade, bounce: 0.25), value: hovering)
        .animation(still ? nil : .smooth(duration: Theme.fade), value: selected)
        .animation(still ? nil : .smooth(duration: Theme.fade), value: closed)
        .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview {
        HStack {
            TabTile(
                tab: Tab(pinned: true), badge: PageDecoration(), rail: false, selected: true, hovering: false,
                watching: false, calling: false)
            TabTile(
                tab: Tab(pinned: true, state: .closed), badge: PageDecoration(), rail: false, selected: false,
                hovering: false, watching: true, calling: false)
        }
        .frame(width: Theme.sidebar).padding()
    }
#endif
