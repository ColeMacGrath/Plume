import SwiftUI

/// Names everything a Chrome extension asks for, and scrolls when the list is too long for a question.
struct ChromeAccessList: View {
    /// The extension to describe.
    let details: ChromeExtension
    /// Whether to name every permission, even those that reach nothing private.
    var complete = false

    var body: some View {
        // One line is enough for an extension that reaches every website.
        if details.sites.count > 8, !details.sites.contains(where: ChromeExtension.isEverywhere) {
            ScrollView {
                ChromeAccess(details: details, complete: complete).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: Theme.commandHeight / 2)
        } else {
            ChromeAccess(details: details, complete: complete)
        }
    }
}
