import SwiftUI

/// The name of the app beside the feather of its icon, at the top of General settings.
///
/// Five clicks on the feather open the feather game. It wiggles more with each one and bursts with the last.
struct SettingsBanner: View {
    /// Opens the game.
    let play: () -> Void
    @State private var taps = SecretTaps()
    @State private var hasBurst = false
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Text("Plume")
            .font(Theme.name)
            .tracking(Theme.nameTracking)
            .foregroundStyle(theme.ink)
            .padding(.horizontal, Theme.outer)
            .frame(maxWidth: .infinity, minHeight: Theme.banner, alignment: .leading)
            .background {
                // The light and dark backgrounds of the app icon.
                LinearGradient(
                    colors: theme.dark
                        ? [Color(rgb: 0x2b1c6e), Color(rgb: 0x0b0824)] : [Color(rgb: 0xfbfdff), Color(rgb: 0xdbe5f0)],
                    startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .trailing) {
                SketchMarks(marks: Self.feather, bounds: CGRect(x: 0, y: 0, width: 330, height: Theme.banner))
                    .frame(width: 330, height: Theme.banner)
                    .keyframeAnimator(initialValue: 0.0, trigger: taps.count) { feather, turn in
                        feather.rotationEffect(.degrees(turn), anchor: Self.middle)
                    } keyframes: { _ in
                        let reach = still ? 0 : Double(taps.count) * 2.2
                        KeyframeTrack {
                            CubicKeyframe(reach, duration: 0.07)
                            CubicKeyframe(-reach, duration: 0.11)
                            CubicKeyframe(reach * 0.5, duration: 0.10)
                            SpringKeyframe(0, duration: 0.25)
                        }
                    }
                    .opacity(hasBurst ? 0 : 1)
                    .contentShape(.rect)
                    .onTapGesture(perform: tap)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .trailing) {
                if hasBurst { FeatherBurst().frame(width: 330, height: Theme.banner) }
            }
            .clipShape(.rect(cornerRadius: Theme.cardRadius))
            .task(id: taps.count) {
                guard taps.count > 0 else { return }
                do {
                    if hasBurst {
                        // The game comes while the last feathers still fly.
                        try await Task.sleep(for: .milliseconds(600))
                        play()
                    }
                    try await Task.sleep(for: SecretTaps.pause)
                } catch { return }
                withAnimation(.easeOut(duration: Theme.slide)) { hasBurst = false }
                taps.reset()
            }
    }

    private func tap() {
        guard !hasBurst, taps.tap() else { return }
        if still { play() } else { hasBurst = true }
    }

    /// The middle of the feather in its own drawing.
    private nonisolated static let middle = UnitPoint(x: 178.0 / 330, y: 78.0 / 138)

    /// The icon’s feather lies on its side and reaches past the edge, so its strands stay large.
    private static let feather = Feather.held(x: 178, y: 78, turned: 38, scale: 0.36)
}

#if DEBUG
    #Preview { SettingsBanner {}.padding().frame(width: 660) }
#endif
