import SwiftUI

/// A letter on a color.
struct LetterIcon: View {
    /// One letter.
    let letter: String
    /// What stands behind it.
    let color: Color
    /// The side, in points.
    let side: CGFloat

    /// Optional mark shown in place of the initial.
    var icon: SpaceIcon?

    var body: some View {
        SpaceBadge(icon: icon, initial: letter)
            .font(.system(size: side * 0.55, weight: .bold, design: .rounded))
            .foregroundStyle(color.swatchInk)
            .frame(width: side, height: side)
            .background(color, in: .rect(cornerRadius: side * 0.28))
            .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview {
        HStack {
            LetterIcon(letter: "P", color: .teal, side: 30)
            LetterIcon(letter: "🌿", color: .green, side: 60)
        }
    }
#endif
