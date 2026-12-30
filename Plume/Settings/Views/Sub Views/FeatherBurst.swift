import SwiftUI

/// Small feathers that fly apart from where the large one was.
struct FeatherBurst: View {
    @State private var isOpen = false

    /// The way of one feather, chosen by hand so that no two of them touch.
    private static let ways: [(x: CGFloat, y: CGFloat, turn: Double, side: CGFloat)] = [
        (-250, -34, -200, 44), (-186, 40, 160, 34), (-140, -52, -120, 40), (-92, 26, 220, 30), (-54, -30, -90, 46),
        (-20, 52, 140, 36), (24, -56, 100, 32), (58, 34, -160, 42), (96, -18, 190, 34), (130, 44, -110, 38),
    ]
    private static let feather = Feather.held(x: 50, y: 50, scale: 0.09)

    var body: some View {
        ZStack {
            ForEach(Self.ways.indices, id: \.self) { index in
                let way = Self.ways[index]
                SketchMarks(marks: Self.feather, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
                    .frame(width: way.side, height: way.side)
                    .rotationEffect(.degrees(isOpen ? way.turn : 0))
                    .scaleEffect(isOpen ? 1 : 0.4)
                    .offset(x: isOpen ? way.x : 0, y: isOpen ? way.y : 0)
                    .opacity(isOpen ? 0 : 1)
            }
        }
        .animation(.easeOut(duration: 0.8), value: isOpen)
        .onAppear { isOpen = true }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview { FeatherBurst().frame(width: 600, height: 140) }
#endif
