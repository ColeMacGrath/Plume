import SwiftUI

/// A borderless line of the sidebar that answers the pointer across its whole width.
struct QuietRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(QuietLine(pressed: configuration.isPressed))
    }
}

/// The line’s own hover state, which a style can’t hold.
private struct QuietLine: ViewModifier {
    let pressed: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.tabRadius)
        let fill = !enabled ? Color.clear : pressed ? theme.selected : hovering ? theme.hover : .clear
        content
            .foregroundStyle(enabled ? theme.ink : theme.inactive)
            .frame(maxWidth: .infinity, minHeight: Theme.tab, alignment: .leading)
            .background(fill, in: shape)
            .contentShape(shape)
            .onHover { hovering = $0 }
            .animation(still ? nil : .smooth(duration: Theme.fade), value: fill)
    }
}

#if DEBUG
    #Preview { Button("New tab") {}.buttonStyle(QuietRowStyle()).frame(width: Theme.sidebar).padding() }
#endif
