import SwiftUI

/// The inside of a question on iPhone and iPad.
///
/// The main button has already grown into its glass.
struct TouchQuestionCard<Content: View>: View {
    /// Inner spacing reserved for the question.
    var inset: CGFloat = Theme.group
    /// Width limit for this family of questions.
    ///
    /// The grown button is always narrower.
    var width: CGFloat = Theme.question
    /// The body shown inside the margins.
    @ViewBuilder let content: () -> Content
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        content()
            .font(.body)
            .foregroundStyle(theme.ink)
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            // A website chooses when it asks, so agreeing waits until the question could be read.
            .delaysAnswers()
    }
}

/// Shared questions use the card of their platform under one name.
typealias QuestionCard = TouchQuestionCard
