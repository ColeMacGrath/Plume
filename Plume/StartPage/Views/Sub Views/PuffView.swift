import SwiftUI

/// A removed pin turning into a cloud that breaks up and disappears.
///
/// With Reduce Motion the pin only fades. The GPU draws the cloud. The app only works out where its twenty pieces are, once per frame, and stops after half a second.
struct PuffView: View {
    /// The pin that was let go.
    let farewell: ShelfFarewell
    /// The sizes from Settings.
    let tuning: ShelfTuning
    /// Removes this view when nothing is left to draw.
    let finish: () -> Void
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let radius = tuning.largest * 0.94
        let side = 2 * Puff.reach * radius
        TimelineView(.animation) { frame in
            let progress = frame.date.timeIntervalSince(farewell.start) / Puff.seconds
            let puff = Puff(progress: progress)
            ZStack {
                PinTile(
                    pin: farewell.pin, side: tuning.largest, hitMargin: 0, focused: false, select: { _ in },
                    tuning: tuning
                )
                .scaleEffect(still ? 1 : 0.7 + 0.3 * puff.icon)
                .opacity(still ? 1 - progress : puff.icon)
                if !still {
                    Rectangle().colorEffect(Self.shader(puff, radius: radius, scale: scale))
                        .frame(width: side, height: side)
                }
            }
        }
        .position(farewell.center)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: farewell.id) {
            do { try await Task.sleep(for: .seconds(Puff.seconds)) } catch { return }
            finish()
        }
    }

    /// Compiles the cloud before the first one is needed, so it starts without a pause.
    static func prepare() async {
        try? await shader(Puff(progress: 0), radius: 1, scale: 1).compile(as: .colorEffect)
    }

    private static func shader(_ puff: Puff, radius: CGFloat, scale: CGFloat) -> Shader {
        ShaderLibrary.puff(
            .float2(Puff.reach * radius, Puff.reach * radius), .floatArray(puff.scaled(by: Float(radius))),
            .float(puff.opacity), .float(scale))
    }
}
