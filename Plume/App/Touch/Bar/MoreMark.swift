import SwiftUI

/// A small arrow on an item that has another one behind it.
struct MoreMark: View {
    /// The direction in which the items pop out.
    let outward: CGVector

    var body: some View {
        Image(
            systemName: outward.dy != 0
                ? "chevron.compact.up" : outward.dx < 0 ? "chevron.compact.left" : "chevron.compact.right"
        )
        .font(.caption2.weight(.bold))
        .opacity(0.7)
        .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview {
        MoreMark(outward: CGVector(dx: 0, dy: -1)).padding()
    }
#endif
