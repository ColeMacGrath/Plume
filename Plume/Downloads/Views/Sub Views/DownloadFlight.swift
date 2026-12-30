import SwiftUI

/// A new file on its way from the click to the Downloads button.
struct DownloadFlight: View {
    /// One flying file.
    struct Path: Identifiable {
        /// Tells one from the next.
        let id = UUID()
        /// Where it begins, in the coordinates of the view that shows it.
        let start: CGPoint
        /// How long it waits for the files before it.
        let delay: Double
    }

    /// Where it begins and when.
    let path: Path
    /// The middle of the button.
    let end: CGPoint
    /// How far it rises first.
    var lift = Theme.flightLift
    /// Runs when it reaches the button.
    let landed: () -> Void
    @State private var isFlying = false

    /// Every part of the movement at one moment.
    private struct Step {
        /// The share of the way across.
        var across = 0.0
        /// The share of the way down.
        var down = 0.0
        /// How far it is above that way.
        var rise = 0.0
        var scale = 0.5
        var opacity = 0.0
    }

    var body: some View {
        let start = path.start, end = end, lift = lift
        FilePaper()
            .keyframeAnimator(initialValue: Step(), trigger: isFlying) { view, step in
                view
                    .scaleEffect(step.scale)
                    .opacity(step.opacity)
                    .position(
                        x: start.x + (end.x - start.x) * step.across,
                        y: start.y + (end.y - start.y) * step.down - lift * step.rise)
            } keyframes: { _ in
                let rising = Theme.flight * Theme.flightRise, falling = Theme.flight - rising
                KeyframeTrack(\.across) {
                    LinearKeyframe(0, duration: path.delay)
                    LinearKeyframe(
                        1, duration: Theme.flight,
                        timingCurve: .bezier(
                            startControlPoint: UnitPoint(x: 0.5, y: 0.05), endControlPoint: UnitPoint(x: 0.6, y: 1)))
                }
                KeyframeTrack(\.down) {
                    LinearKeyframe(0, duration: path.delay + rising)
                    LinearKeyframe(1, duration: falling, timingCurve: .easeIn)
                }
                KeyframeTrack(\.rise) {
                    LinearKeyframe(0, duration: path.delay)
                    LinearKeyframe(1, duration: rising, timingCurve: .easeOut)
                    LinearKeyframe(0, duration: falling, timingCurve: .easeIn)
                }
                KeyframeTrack(\.scale) {
                    LinearKeyframe(0.5, duration: path.delay)
                    LinearKeyframe(1.1, duration: rising, timingCurve: .easeOut)
                    LinearKeyframe(0.28, duration: falling, timingCurve: .easeIn)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(0, duration: path.delay)
                    LinearKeyframe(1, duration: rising * 0.5)
                    LinearKeyframe(0.9, duration: Theme.flight - rising * 0.5)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { isFlying = true }
            .task {
                do { try await Task.sleep(for: .seconds(path.delay + Theme.flight)) } catch { return }
                landed()
            }
    }
}

#if DEBUG
    #Preview {
        DownloadFlight(path: .init(start: CGPoint(x: 320, y: 60), delay: 0), end: CGPoint(x: 40, y: 260)) {}
            .frame(width: 400, height: 300)
    }
#endif
