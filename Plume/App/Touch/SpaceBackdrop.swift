import SwiftUI

/// The color of a space, fading down behind a start page, the tab overview or the sidebar.
struct SpaceBackdrop: View {
    /// The color of the space.
    let color: Color
    /// How strong the color is at the top.
    var top = 0.35
    /// How strong the color is at the bottom.
    var bottom = 0.12

    var body: some View {
        LinearGradient(colors: [color.opacity(top), color.opacity(bottom)], startPoint: .top, endPoint: .bottom)
            .background(.background)
    }
}

#if DEBUG
    #Preview {
        SpaceBackdrop(color: .teal, top: 0.32, bottom: 0.06)
    }
#endif
