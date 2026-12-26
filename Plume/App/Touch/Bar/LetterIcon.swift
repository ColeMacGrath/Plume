import SwiftUI

/// A letter on a color.
struct LetterIcon: View {
    /// One letter.
    let letter: String
    /// What stands behind it.
    let color: Color
    /// The side, in points.
    let side: CGFloat

    var body: some View {
        Text(verbatim: letter)
            .font(.system(size: side * 0.55, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(color, in: .rect(cornerRadius: side * 0.28))
            .accessibilityHidden(true)
    }
}
