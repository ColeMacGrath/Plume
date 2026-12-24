import SwiftUI

extension EnvironmentValues {
    /// Whether the surrounding question has been readable long enough to accept a yes.
    ///
    /// It starts as false, so a question that forgets to start the wait can’t be agreed to at all.
    @Entry var acceptsAnswers = false
    /// Whether the surrounding question is visible, so a field in it can take the keyboard.
    @Entry var showsQuestion = true
}

extension View {
    /// Makes the buttons that agree wait until the person had time to see the question.
    ///
    /// A website chooses when its question appears, so it could place one under a click or a key press meant for the
    /// page. The wait starts again when the window becomes active. It doesn’t depend on motion, transparency or contrast
    /// settings. Mark the buttons that agree with ``agrees()``. Refusing works at once.
    ///
    /// - Parameter shown: Whether the question is visible yet.
    /// - Returns: The question, with its state in the environment.
    func delaysAnswers(shown: Bool = true) -> some View { modifier(AnswerDelay(shown: shown)) }

    /// Keeps a control that agrees to a question off during its first moment.
    ///
    /// A view around it must start the wait, as ``QuestionCard`` does for every question it holds.
    ///
    /// - Returns: The control, which brightens when it can be used.
    func agrees() -> some View { modifier(Agreement()) }
}

private struct AnswerDelay: ViewModifier {
    let shown: Bool
    @Environment(\.appearsActive) private var active
    @State private var ready = false

    func body(content: Content) -> some View {
        let readable = shown && active
        content
            .environment(\.acceptsAnswers, readable && ready)
            .environment(\.showsQuestion, shown)
            .task(id: readable) {
                ready = false
                guard readable else { return }
                do { try await Task.sleep(for: Theme.answerDelay) } catch { return }
                ready = true
            }
    }
}

private struct Agreement: ViewModifier {
    @Environment(\.acceptsAnswers) private var accepts
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content
            .disabled(!accepts)
            .animation(still ? nil : .easeOut(duration: Theme.fade), value: accepts)
    }
}
