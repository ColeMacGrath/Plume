import SwiftUI

/// Asks before every tab closes, because only one closed tab can come back.
struct CloseAllQuestion: ViewModifier {
    /// The window.
    @Bindable var stage: Stage

    func body(content: Content) -> some View {
        content.alert("Close all tabs?", isPresented: $stage.isClosingAll, presenting: stage.closingAll) { tabs in
            Button("Close all tabs", role: .destructive) { stage.closeAll(of: tabs) }
            Button("Cancel", role: .cancel) {}
        } message: { tabs in
            if !tabs.isPrivate { Text("Your pinned sites stay.") }
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview(prepare: { $0.isClosingAll = true }) { Color.clear.modifier(CloseAllQuestion(stage: $0)) }
    }
#endif
