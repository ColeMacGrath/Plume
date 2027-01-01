import SwiftUI

/// Gives the search field what someone typed on the start page before the field had the keyboard.
///
/// It stands apart from ``SearchCard``, so those letters don’t draw the whole card again.
struct TypedAhead: ViewModifier {
    /// The window that kept the letters.
    let stage: Stage
    /// The text of the field.
    let model: CommandBarModel

    func body(content: Content) -> some View {
        content.onChange(of: stage.typed, initial: true) {
            guard !stage.typed.isEmpty else { return }
            model.text += stage.typed
            stage.typed = ""
        }
    }
}
