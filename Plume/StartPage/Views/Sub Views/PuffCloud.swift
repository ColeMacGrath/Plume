import SwiftUI

/// Something small turning into a cloud that breaks up and disappears.
///
/// With Reduce Motion it only fades. The GPU draws the cloud. The app only works out where its pieces are, once per frame, and stops after half a second.
struct PuffCloud<Icon: View>: View {
    /// When it was let go.
    let start: Date
    /// The size of the cloud, from its middle.
    let radius: CGFloat
    /// Removes this view when nothing is left to draw.
    let finish: () -> Void
    /// What turns into a cloud.
    @ViewBuilder let icon: Icon
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let side = 2 * Puff.reach * radius
        TimelineView(.animation) { frame in
            let progress = frame.date.timeIntervalSince(start) / Puff.seconds
            let puff = still ? nil : Puff(progress: progress)
            ZStack {
                icon
                    .scaleEffect(puff.map { 0.7 + 0.3 * $0.icon } ?? 1)
                    .opacity(puff?.icon ?? 1 - progress)
                if let puff {
                    Rectangle().colorEffect(PuffShader.cloud(puff, radius: radius, scale: scale))
                        .frame(width: side, height: side)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: start) {
            do { try await Task.sleep(for: .seconds(Puff.seconds)) } catch { return }
            finish()
        }
    }
}

/// The shader that draws the cloud.
enum PuffShader {
    /// Compiles the cloud before the first one is needed, so it starts without a pause.
    static func prepare() async {
        try? await cloud(Puff(progress: 0), radius: 1, scale: 1).compile(as: .colorEffect)
    }

    /// Prepares one frame of the cloud.
    ///
    /// - Parameters:
    ///   - puff: Where the pieces are.
    ///   - radius: The size of the cloud.
    ///   - scale: The pixels in a point.
    /// - Returns: The effect for a square that surrounds the cloud.
    static func cloud(_ puff: Puff, radius: CGFloat, scale: CGFloat) -> Shader {
        ShaderLibrary.puff(
            .float2(Puff.reach * radius, Puff.reach * radius), .floatArray(puff.scaled(by: Float(radius))),
            .float(puff.opacity), .float(scale))
    }
}
