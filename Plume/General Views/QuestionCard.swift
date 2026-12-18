import SwiftUI

/// A stable reading surface for a decision owned by the selected tab.
struct QuestionCard<Content: View>: View {
    /// Inner spacing reserved for the question.
    var inset: CGFloat = Theme.margin
    /// The body shown inside the margins.
    @ViewBuilder let content: () -> Content
    @Environment(\.plumeTheme) private var theme
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var presented = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius)
        let solid = opaque || theme.increased || !active
        ScrollView {
            content()
                .font(Theme.body)
                .foregroundStyle(theme.ink)
                .buttonBorderShape(.capsule)
                .padding(inset)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: Theme.question)
        .clipShape(shape)
        .background(solid ? theme.surface : .clear, in: shape)
        .glassEffect(solid ? .identity : .regular.tint(theme.tint), in: shape)
        .overlay { shape.strokeBorder(theme.divider).allowsHitTesting(false) }
        .shadow(color: opaque || (!presented && !still) ? .clear : theme.shadow, radius: Theme.margin, y: Theme.gap)
        .padding(.horizontal, Theme.indent)
        .padding(.bottom, Theme.inset)
        .overlay {
            shape.strokeBorder(theme.accent.opacity(presented || still ? 0 : 0.65))
                .padding(.horizontal, Theme.indent)
                .padding(.bottom, Theme.inset)
                .allowsHitTesting(false)
        }
        .animation(still ? nil : .easeOut(duration: Theme.questionFade), value: presented)
        .onAppear { presented = true }
    }
}

#if DEBUG
    #Preview("Message") { QuestionCard { Text("Website message") } }
    #Preview("Empty") { QuestionCard { EmptyView() } }
    #Preview("Long") { QuestionCard { Text(verbatim: String(repeating: "Notes ", count: 180)) } }
    #Preview("Error") { QuestionCard { Text("Location settings unavailable") } }
#endif
