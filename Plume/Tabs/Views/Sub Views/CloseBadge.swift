import SwiftUI

/// The close button on the edge of an open tab that shows only its icon.
///
/// It waits for the pointer to rest, so a quick click on the tab never lands on it.
struct CloseBadge: View {
    /// How long the pointer rests on the tab first.
    static let rest = Duration.milliseconds(150)

    /// Closes the page, while a pin keeps its place.
    let close: () -> Void
    @State private var ready = false
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            if ready {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: Theme.gap, weight: .bold))
                        .foregroundStyle(theme.ink)
                        .frame(width: Theme.margin, height: Theme.margin)
                        .background(theme.surface, in: Circle())
                        .overlay { Circle().strokeBorder(theme.divider, lineWidth: Theme.rule) }
                        .shadow(color: theme.shadow, radius: Theme.hair, y: Theme.rule)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close tab")
                .help("Close tab")
                .transition(OpacityTransition().combined(with: ScaleTransition(still ? 1 : 0.6)))
            }
        }
        .frame(width: Theme.margin, height: Theme.margin)
        .task {
            do { try await Task.sleep(for: Self.rest) } catch { return }
            withAnimation(still ? nil : .spring(duration: Theme.fade, bounce: 0.3)) { ready = true }
        }
    }
}

#if DEBUG
    #Preview { CloseBadge {}.padding() }
#endif
