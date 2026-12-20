import SwiftUI

/// A temporary trusted surface that reappears at the top center without resizing the movie.
struct FullScreenControls<Content: View>: View {
    /// Keeps Escape available while the visible control is hidden.
    let exit: () -> Void
    /// Browser-owned site identity and the native exit control.
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showing = true
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let theme = Theme(dark: scheme == .dark, increased: contrast == .increased)
        let shape = RoundedRectangle(cornerRadius: Theme.noticeRadius)
        let solid = opaque || contrast == .increased
        let pinned = hovering || focused || voiceOver
        ZStack(alignment: .top) {
            if showing || pinned {
                content()
                    .foregroundStyle(theme.ink)
                    .background {
                        // The full-screen host must remain legible over both black and bright movie frames.
                        shape.fill(solid ? theme.surface : theme.floating)
                            .glassEffect(solid ? .identity : .regular, in: shape)
                            .allowsHitTesting(false)
                    }
                    .contentShape(shape)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("fullScreenNotice")
                    .focused($focused)
                    .transition(.opacity)
            } else {
                Color.clear.frame(width: Theme.line, height: Theme.row)
                    .contentShape(Rectangle())
                    .background {
                        Button(action: exit) { Color.clear }
                            .buttonStyle(.plain)
                            .keyboardShortcut(.cancelAction)
                            .allowsHitTesting(false)
                    }
                    .accessibilityHidden(true)
            }
        }
        .onHover { inside in
            hovering = inside
            if inside { showing = true }
        }
        .task(id: pinned) {
            guard !pinned else { return }
            showing = true
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            withAnimation(still ? nil : .easeOut(duration: Theme.questionFade)) { showing = false }
        }
    }
}
