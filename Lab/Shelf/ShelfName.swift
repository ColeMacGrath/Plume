import SwiftUI

/// Floating site title and keyboard shortcut label shown above the active shelf icon.
struct ShelfName: View {
    /// Title of the pointed or focused site.
    let title: String
    /// One-based slot number on the shelf.
    let number: Int
    /// Primary ink color matching dark or light mode.
    let ink: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: title).font(.system(size: 16, weight: .semibold))
            Text(verbatim: "⌘\(number)").font(.system(size: 14, weight: .medium))
        }
        .foregroundStyle(ink)
        .lineLimit(1)
        .truncationMode(.middle)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityHidden(true)
    }
}
