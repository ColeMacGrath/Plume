import SwiftUI

/// Keeps a name on one line, and gives it more room at the accessibility text sizes.
struct NameLines: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        content
            .lineLimit(size.isAccessibilitySize ? 3 : 1)
            .minimumScaleFactor(size.isAccessibilitySize ? 0.6 : 1)
    }
}
