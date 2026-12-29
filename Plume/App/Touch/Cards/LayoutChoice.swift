import SwiftUI

/// A picture to press, with its name and a check.
struct LayoutChoice<Picture: View>: View {
    /// Its name.
    let title: LocalizedStringKey
    /// Whether it is the current choice.
    let isChosen: Bool
    /// The color of the space.
    let color: Color
    /// Runs when a person chooses it.
    let choose: () -> Void
    /// The small drawing.
    @ViewBuilder let picture: Picture

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 10) {
                picture
                Label(title, systemImage: isChosen ? "checkmark.circle.fill" : "circle").font(
                    .subheadline.weight(.semibold))
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(.fill.tertiary, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(lineWidth: isChosen ? 2 : 0).spaceInk(color) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

#if DEBUG
    #Preview {
        LayoutChoice(title: "Mac", isChosen: true, color: .teal, choose: {}) {
            LayoutPicture(style: .mac, color: .teal)
        }
        .padding()
    }
#endif
