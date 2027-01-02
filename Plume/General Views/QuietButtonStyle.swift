import SwiftUI

/// A borderless symbol button that answers the pointer and a press, for the sidebar’s small controls.
struct QuietButtonStyle: ButtonStyle {
    /// The area that takes clicks.
    var size = CGSize(width: Theme.control, height: Theme.control)
    /// The radius of the backing under the pointer.
    var radius = Theme.gap

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(QuietTouch(pressed: configuration.isPressed, size: size, radius: radius))
    }
}

/// The button’s own hover state, which a style can’t hold.
private struct QuietTouch: ViewModifier {
    let pressed: Bool
    let size: CGSize
    let radius: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        let marked = enabled && (hovering || pressed)
        content
            .foregroundStyle(enabled ? theme.ink : theme.inactive.opacity(theme.increased ? 1 : 0.55))
            .scaleEffect(pressed && !still ? 0.9 : 1)
            .frame(width: size.width, height: size.height)
            .background(marked ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: radius))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(still ? nil : .smooth(duration: Theme.fade), value: marked)
            .animation(still ? nil : .spring(duration: Theme.fade, bounce: 0.3), value: pressed)
    }
}

#if DEBUG
    #Preview {
        HStack {
            Button("Back", systemImage: "arrow.backward") {}
            Button("Forward", systemImage: "arrow.forward") {}.disabled(true)
        }
        .labelStyle(.iconOnly).buttonStyle(QuietButtonStyle()).padding()
    }
#endif
