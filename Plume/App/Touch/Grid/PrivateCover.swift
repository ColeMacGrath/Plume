import SwiftUI

/// What a private tab shows on its card.
///
/// Its page, name, address and icon stay on the page itself.
struct PrivateCover: View {
    /// The private space.
    let space: TouchSpace
    /// How much smaller the page around it is drawn, so the mask keeps its size.
    var scale: CGFloat = 1

    var body: some View {
        ZStack {
            Rectangle().fill(.background)
            space.color.opacity(0.2)
            SpaceMark(space: space).imageScale(.large).spaceInk(space.color).scaleEffect(1 / max(scale, 0.01))
        }
        .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview {
        PrivateCover(space: TouchSpace(privately: UUID())).frame(width: 180, height: 260)
    }
#endif
