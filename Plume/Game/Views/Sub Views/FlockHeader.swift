import SwiftUI

/// The score above the game, and the button that pauses or leaves it.
struct FlockHeader: View {
    /// The game to describe.
    let model: GameModel
    /// Leaves the game.
    ///
    /// A window on the Mac has its own button for that.
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            if model.phase != .ready {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.score, format: .number).font(.title.bold()).monospacedDigit()
                    Text("Best \(max(model.best, model.score))").font(.subheadline).monospacedDigit()
                    FlockToolLabel(tool: model.tool)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: .rect(cornerRadius: 18))
                .accessibilityElement(children: .combine)
            }
            Spacer()
            if model.isPlaying {
                Button("Pause", systemImage: "pause.fill", action: model.pause)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.extraLarge)
                    .help("Pause")
            } else {
                #if os(iOS)
                    Button("Close", systemImage: "xmark", role: .close, action: close)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.extraLarge)
                        .accessibilityIdentifier("closeGame")
                #endif
            }
        }
        .foregroundStyle(.primary)
    }
}
