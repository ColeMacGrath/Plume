import SwiftUI

extension View {
    /// Reports the pointer of a trackpad or a mouse over this view.
    ///
    /// - Parameters:
    ///   - hovering: Turns true while the pointer is there.
    ///   - reach: How far the place goes beyond the top and leading edges.
    /// - Returns: The same view, without a change to its size.
    func tracksHover(_ hovering: Binding<Bool>, reach: CGSize) -> some View {
        padding(.leading, reach.width).padding(.top, reach.height)
            .contentShape(.hoverEffect, .rect)
            .onHover { hovering.wrappedValue = $0 }
            .padding(.leading, -reach.width).padding(.top, -reach.height)
    }
}
