/// How long something must be readable before it accepts a yes.
///
/// This is a protection, not an animation. A website chooses when a question or a list appears, so it could place one
/// under a click or a key press that was meant for the page. Nothing that only looks different may change it.
nonisolated enum QuestionTiming {
    /// The wait before an answer counts.
    static let readable = Duration.milliseconds(500)
}
