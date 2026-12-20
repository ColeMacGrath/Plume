import SwiftUI

/// A noninteractive Metal rendering of the current flight, separate from the live document.
struct GenieSheet: View {
    /// The active movement.
    let flight: GenieFlight
    /// The tile, its original frame and any temporary page picture.
    let trip: ShelfTrip
    /// Freezes the last frame during the brief handoff to the real page.
    let arrived: Bool
    @Environment(SettingsModel.self) private var preferences: SettingsModel?
    @Environment(\.displayScale) private var scale

    var body: some View {
        let tuning = preferences?.shelfTuning ?? .compact
        GeometryReader { proxy in
            let size = proxy.size
            let icon = trip.icon
            TimelineView(.animation(paused: arrived)) { frame in
                let shape = GenieShape(progress: arrived ? 1 : flight.progress(at: frame.date), icon: icon, size: size)
                ZStack(alignment: .topLeading) {
                    GenieContent(trip: trip)
                        .frame(width: size.width, height: size.height)
                        .layerEffect(Self.shader(shape, size: size, scale: scale), maxSampleOffset: size)
                    PinTile(
                        pin: trip.pin, side: icon.width, hitMargin: 0, focused: false, select: { _ in }, tuning: tuning
                    )
                    .opacity(shape.iconOpacity)
                    .position(x: icon.midX, y: icon.midY)
                }
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Compiles the layer effect once before it is needed, leaving the first frame free.
    static func prepare() async {
        let icon = CGRect(origin: .zero, size: CGSize(width: Theme.icon, height: Theme.icon))
        let shape = GenieShape(progress: 1, icon: icon, size: Theme.window)
        try? await shader(shape, size: Theme.window, scale: 1).compile(as: .layerEffect)
    }

    private static func shader(_ shape: GenieShape, size: CGSize, scale: Double) -> Shader {
        ShaderLibrary.genie(
            .float2(size), .float4(shape.top, shape.bottom, shape.neck, shape.pull), .float2(shape.left, shape.right),
            .float(1), .float(shape.shadow), .float(shape.opacity), .float(scale)
        )
    }
}
