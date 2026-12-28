import SwiftUI

/// What the person does on a page, for the few parts of its drawing that answer.
@Observable final class SketchMood {
    /// The pointer in the window, or nil while it is outside the page.
    var pointer: CGPoint?
    /// Whether the person points at the main button.
    var isRehearsing = false
}

/// Tells the drawing on the same page that the person points at its main button.
private struct Rehearsal: ViewModifier {
    let onFocus: Bool
    @Environment(SketchMood.self) private var mood: SketchMood?
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .onHover { mood?.isRehearsing = $0 }
            .onChange(of: isFocused) { if onFocus { mood?.isRehearsing = isFocused } }
    }
}

extension View {
    /// Lets the page’s drawing act out what this button does.
    ///
    /// - Parameter onFocus: Whether keyboard focus also counts. Turn it off for a button that is focused from the start.
    /// - Returns: The button, which the drawing now watches.
    func rehearses(onFocus: Bool = true) -> some View { modifier(Rehearsal(onFocus: onFocus)) }
}
