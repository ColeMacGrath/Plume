import SwiftUI

/// The menu in the middle of the divider, for a pointer that rests there.
///
/// Only the middle counts and only after a short wait, so moving from one page to the other never opens it. The divider
/// below keeps every click and drag.
struct SplitMenu: View {
    /// Returns to a single document.
    let separate: () -> Void
    @State private var near = false
    @State private var over = false
    @State private var open = false
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid

    /// Long enough to rest there on purpose.
    private static let wait = Duration.milliseconds(300)
    /// Long enough to reach the menu from the divider.
    private static let grace = Duration.milliseconds(250)

    var body: some View {
        let inside = near || over
        HoverTracking(hovering: $near)
            .frame(width: Theme.margin, height: Theme.header * 2)
            .accessibilityHidden(true)
            .overlay(alignment: .bottom) {
                if open {
                    VStack(alignment: .leading, spacing: Theme.compact) {
                        SplitActions { separate() }
                    }
                    .buttonStyle(QuietRowStyle())
                    .fixedSize()
                    .padding(Theme.gap)
                    .background(solid ? theme.surface : .clear, in: .rect(cornerRadius: Theme.cardRadius))
                    .glassEffect(
                        solid ? .identity : .regular.tint(theme.floating), in: .rect(cornerRadius: Theme.cardRadius)
                    )
                    .onHover { over = $0 }
                    // Below the middle, so the divider stays free to drag.
                    .alignmentGuide(.bottom) { $0[.top] }
                    .transition(
                        OpacityTransition().combined(with: ScaleTransition(still ? 1 : 0.96, anchor: .top)))
                }
            }
            .animation(still ? nil : .smooth(duration: Theme.fade), value: open)
            .task(id: inside) {
                do { try await Task.sleep(for: inside ? Self.wait : Self.grace) } catch { return }
                // Someone who drags the divider doesn’t want its menu.
                open = inside && (open || NSEvent.pressedMouseButtons == 0)
            }
    }
}

#if DEBUG
    #Preview { SplitMenu {}.frame(width: Theme.question, height: Theme.question) }
#endif
