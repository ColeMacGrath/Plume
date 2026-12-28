import SwiftUI

/// Leaves the failed page, which Escape always does as well.
struct BackButton: View {
    /// Where the button leads, in the words of this page.
    let title: LocalizedStringResource
    /// Whether leaving is the first thing to suggest.
    let isMain: Bool
    /// Leaves the page.
    let action: () -> Void

    /// Creates the button.
    ///
    /// - Parameters:
    ///   - title: Where the button leads, in the words of this page.
    ///   - isMain: Whether leaving is the first thing to suggest.
    ///   - action: Leaves the page.
    init(title: LocalizedStringResource, isMain: Bool, _ action: @escaping () -> Void) {
        self.title = title
        self.isMain = isMain
        self.action = action
    }

    var body: some View {
        let button = Button(action: action) { Text(title) }.keyboardShortcut(.cancelAction)
        if isMain {
            // The button has the focus from the start, which says nothing about what the person wants.
            button.prominent().rehearses(onFocus: false)
        } else {
            button.buttonStyle(.glass)
        }
    }
}
