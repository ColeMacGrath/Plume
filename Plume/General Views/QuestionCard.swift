import SwiftUI

/// A stable reading surface for a decision owned by the selected tab.
struct QuestionCard<Content: View>: View {
    /// Inner spacing reserved for the question.
    var inset: CGFloat = Theme.group
    /// Width limit for this family of questions.
    var width: CGFloat = Theme.question
    /// Extra contrast for warnings anchored over content of unpredictable brightness.
    var readingSurface: Color = .clear
    /// The body shown inside the margins.
    @ViewBuilder let content: () -> Content
    @Environment(\.plumeTheme) private var theme
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(QuestionPlacement.self) private var placement: QuestionPlacement?
    @State private var presented = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius)
        let solid = opaque || theme.increased || !active
        let motion = placement != nil && !solid
        let visible = !motion || presented
        let question = content()
            .font(Theme.body)
            .foregroundStyle(theme.ink)
            .buttonBorderShape(.capsule)
            .padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        ViewThatFits(in: .vertical) {
            question
            ScrollView { question }
                .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: width)
        .background(readingSurface)
        .clipShape(shape)
        .opacity(visible ? 1 : 0)
        .disabled(!visible)
        .allowsHitTesting(visible)
        .accessibilityHidden(true, isEnabled: !visible)
        .background {
            if motion {
                QuestionGlass(immediate: presented) { presented = true }
            } else {
                shape.fill(solid ? theme.surface : .clear)
                    .glassEffect(solid ? .identity : .regular, in: shape)
                    .overlay { shape.strokeBorder(theme.divider) }
                    .shadow(color: opaque ? .clear : theme.shadow, radius: Theme.margin, y: Theme.gap)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: motion, initial: true) {
            if !motion { presented = true }
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("questionDocument"))
        } action: { rect in
            if motion { placement?.bounds = rect }
        }
        .padding(.horizontal, Theme.indent)
        .padding(.bottom, Theme.inset)
    }
}

#if DEBUG
    #Preview("Message") { QuestionCard { Text("Website message") } }
    #Preview("Empty") { QuestionCard { EmptyView() } }
    #Preview("Long") { QuestionCard { Text(verbatim: String(repeating: "Notes ", count: 180)) } }
    #Preview("Error") { QuestionCard { Text("Location settings unavailable") } }
#endif
