import SwiftUI

/// Native controls that leave the compact movie unobstructed when the pointer leaves.
struct FloatingVideoView: View {
    /// The verified ASCII site, independent of the document title.
    let site: String
    /// The selected page’s isolated playback and restore controls.
    let player: VideoPresentation
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityVoiceOverEnabled) private var spoken
    @FocusState private var focused: Bool
    @State private var hovering = false
    @State private var introducing = true

    var body: some View {
        let visible = introducing || hovering || focused || spoken
        let opaque = solid || theme.increased
        ZStack(alignment: .bottom) {
            Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture())
            HStack(spacing: Theme.space) {
                Button {
                    player.updatePlayback(toggle: true)
                } label: {
                    if player.paused {
                        Label("Resume", systemImage: "play.fill")
                    } else {
                        Label("Pause", systemImage: "pause.fill")
                    }
                }
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityIdentifier("videoPlayback")
                Text(verbatim: site)
                    .font(Theme.host)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(Text(verbatim: site))
                Button("Restore window", systemImage: "arrow.up.left.and.arrow.down.right", action: player.end)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("restoreVideo")
                    .help("Restore window")
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .foregroundStyle(theme.ink)
            .focused($focused)
            .padding(.horizontal, Theme.indent)
            .frame(height: Theme.address + Theme.gap)
            .background(opaque ? theme.surface : theme.surface.opacity(0.82), in: Capsule())
            .glassEffect(opaque ? .identity : .regular, in: .capsule)
            .padding(Theme.space)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .animation(still ? nil : .smooth(duration: Theme.fade), value: visible)
        }
        .onHover { inside in
            hovering = inside
            if inside { player.updatePlayback(toggle: false) }
        }
        .task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            introducing = false
        }
    }
}
