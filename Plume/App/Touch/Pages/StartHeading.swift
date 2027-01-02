import SwiftUI

/// The time, the day and the space above the pinned sites in the touch style.
///
/// It leaves out what doesn’t fit, the space first and then the time.
struct StartHeading: View {
    /// The space on screen.
    let space: TouchSpace
    /// The room between the top of the page and the sites.
    let room: CGSize

    var body: some View {
        if room.height > 72 {
            VStack(spacing: 14) {
                StartClock(size: min(Theme.clock, room.height * 0.56, room.width * 0.25))
                if room.height > 150 {
                    Label {
                        Text(verbatim: space.name).lineLimit(1)
                    } icon: {
                        if space.isPrivate {
                            Image(systemName: "theatermasks.fill").accessibilityHidden(true)
                        } else if let icon = space.icon {
                            SpaceBadge(icon: icon)
                        } else {
                            Circle().fill(space.color).frame(width: 10, height: 10)
                                .overlay { Circle().stroke(.primary.opacity(0.6), lineWidth: 1.5) }
                                .accessibilityHidden(true)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
            .padding(.horizontal, 12)
            .background { StartShade() }
            // VoiceOver reads it as one line and skips the decoration.
            .accessibilityElement(children: .combine)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview(sites: []) { StartHeading(space: $0.browser.space, room: CGSize(width: 400, height: 200)) }
    }
#endif
