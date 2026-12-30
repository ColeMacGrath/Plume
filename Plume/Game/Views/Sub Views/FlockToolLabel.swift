import SwiftUI

/// The name of the flock's tool, which jumps briefly when a letter brings a new one.
struct FlockToolLabel: View {
    /// The tool to name.
    let tool: FlockTool

    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        Label(name, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .symbolEffect(.bounce, options: .nonRepeating, value: isCalm ? 0 : tool.rawValue)
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.2), value: tool)
            .padding(.top, 4)
    }

    private var name: LocalizedStringKey {
        switch tool {
        case .quill: "Quill"
        case .pen: "Fountain pen"
        case .brush: "Brush"
        case .cannon: "Ink cannon"
        }
    }

    private var symbol: String {
        switch tool {
        case .quill: "pencil.line"
        case .pen: "pencil.tip"
        case .brush: "paintbrush.pointed.fill"
        case .cannon: "burst.fill"
        }
    }
}
