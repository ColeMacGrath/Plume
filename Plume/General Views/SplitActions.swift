import SwiftUI

/// The two actions of the separator: hide or show the gap, and leave the split view.
struct SplitActions: View {
    /// Whether the gap can go away.
    ///
    /// The fold of a partly folded iPhone Duo can’t.
    var hasGapChoice = true
    /// Leaves the split view.
    ///
    /// Both pages stay tabs.
    let leave: () -> Void
    @AppStorage(SplitGap.key) private var hidden = false

    var body: some View {
        if hasGapChoice {
            Button(
                hidden ? "Show the gap" : "Hide the gap",
                systemImage: hidden ? "rectangle.split.2x1" : "rectangle.split.2x1.slash"
            ) { hidden.toggle() }
        }
        Button("Leave split view", systemImage: "rectangle", action: leave)
    }
}
