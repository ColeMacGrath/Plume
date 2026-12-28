import SwiftUI

/// A button that knows its height on the stage, so the next page opens beside it.
struct PlacedButton<Label: View>: View {
    /// The window.
    let stage: Stage
    /// Runs with the place of the tap.
    let action: (CGPoint) -> Void
    /// What the button shows.
    @ViewBuilder var label: Label
    @State private var y: CGFloat = 0

    var body: some View {
        Button {
            action(CGPoint(x: stage.pageArea.minX, y: y))
        } label: {
            label
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGFloat.self) {
            $0.frame(in: .named(StageView.space)).midY
        } action: {
            y = $0
        }
    }
}
