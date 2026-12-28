import SwiftUI

/// Asks before every tab closes, because only one closed tab can come back.
struct CloseAllQuestion: ViewModifier {
    /// The window.
    @Bindable var stage: Stage

    func body(content: Content) -> some View {
        content.alert("Close all tabs?", isPresented: $stage.isClosingAll) {
            Button("Close all tabs", role: .destructive) { stage.closeAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            if !stage.browser.space.isPrivate { Text("Your pinned sites stay.") }
        }
    }
}
