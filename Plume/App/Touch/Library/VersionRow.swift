import SwiftUI

/// The version of Plume at the end of Settings.
///
/// Five taps on it open the feather game. A feather comes with the third one, wiggles more with the next and bursts
/// with the last.
struct VersionRow: View {
    /// Opens the game.
    let play: () -> Void
    @State private var taps = SecretTaps()
    @Environment(\.accessibilityReduceMotion) private var still

    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    private static let feather = Feather.held(x: 50, y: 50, scale: 0.09)

    var body: some View {
        LabeledContent("Version") {
            HStack {
                feather
                Group {
                    if let left = taps.left { Text("\(left) more…") } else { Text(verbatim: version) }
                }
                .muted()
                .transition(.opacity)
            }
        }
        .overlay { if isDone, !still { FeatherBurst().scaleEffect(0.55) } }
        .contentShape(.rect)
        .onTapGesture { if !isDone { _ = taps.tap() } }
        .animation(.easeOut(duration: 0.15), value: taps)
        .sensoryFeedback(trigger: taps.count) { _, count in count > 2 ? .impact(weight: .light) : nil }
        .task(id: taps.count) {
            guard taps.count > 0 else { return }
            do {
                if isDone {
                    // The game comes while the last feathers still fly.
                    if !still { try await Task.sleep(for: .milliseconds(600)) }
                    play()
                } else {
                    try await Task.sleep(for: SecretTaps.pause)
                }
            } catch { return }
            taps.reset()
        }
    }

    private var isDone: Bool { taps.count == SecretTaps.goal }

    private var feather: some View {
        SketchMarks(marks: Self.feather, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
            .frame(width: 28, height: 28)
            // It may not make the row taller than its neighbors.
            .padding(.vertical, -6)
            .keyframeAnimator(initialValue: 0.0, trigger: taps.count) { feather, turn in
                feather.rotationEffect(.degrees(turn))
            } keyframes: { _ in
                let reach = still || taps.left == nil ? 0 : Double(taps.count) * 7
                KeyframeTrack {
                    CubicKeyframe(reach, duration: 0.07)
                    CubicKeyframe(-reach, duration: 0.11)
                    CubicKeyframe(reach * 0.5, duration: 0.10)
                    SpringKeyframe(0, duration: 0.25)
                }
            }
            .scaleEffect(taps.left == nil && !still ? 0.4 : 1)
            .opacity(taps.left == nil ? 0 : 1)
            .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview { Form { VersionRow {} } }
#endif
