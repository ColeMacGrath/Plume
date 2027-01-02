import SwiftUI

/// Measures the window and fills all of it, including the parts beside a camera or below a title bar.
///
/// The sheet never mirrors for right-to-left languages, because the lanes aren't text.
struct FlockWindowReader<Content: View>: View {
    /// The content, which gets the perspective that fits the window.
    @ViewBuilder let content: (FlockField) -> Content

    var body: some View {
        GeometryReader { proxy in
            content(field(proxy)).ignoresSafeArea()
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func field(_ proxy: GeometryProxy) -> FlockField {
        let insets = proxy.safeAreaInsets
        let size = CGSize(
            width: proxy.size.width + insets.leading + insets.trailing,
            height: proxy.size.height + insets.top + insets.bottom)
        let safe = CGRect(origin: CGPoint(x: insets.leading, y: insets.top), size: proxy.size)
        let corners = proxy.containerCornerInsets
        return FlockField(
            size: size, safe: safe, fold: fold(proxy)?.offsetBy(dx: insets.leading, dy: insets.top),
            topOverlap: max(corners.topLeading.height, corners.topTrailing.height))
    }

    /// The fold of an iPhone Duo while it is partly folded.
    private func fold(_ proxy: GeometryProxy) -> CGRect? {
        #if os(iOS)
            if #available(iOS 27.1, *) {
                return proxy.reservedRegions(kind: .division, layoutDirectionBehavior: .fixed).first?.frame
            }
        #endif
        return nil
    }
}
