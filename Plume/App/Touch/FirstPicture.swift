import SwiftUI

/// What stands on screen until the storage is open: the page’s background and the empty bar, in their final places.
struct FirstPicture: View {
    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let geometry = BarGeometry(
                size: CGSize(
                    width: proxy.size.width + insets.leading + insets.trailing,
                    height: proxy.size.height + insets.top + insets.bottom),
                insets: insets)
            ZStack {
                Theme.page
                ForEach([BarControl.spaces, .main, .tabs], id: \.self) { control in
                    GlassDrop(frame: geometry.rest(control)) { Color.clear }
                }
            }
            .ignoresSafeArea()
        }
        .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview {
        FirstPicture()
    }
#endif
