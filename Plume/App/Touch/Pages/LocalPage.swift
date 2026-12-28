import SwiftUI

/// A file from this device, between the status bar and the bar.
struct LocalPage: View {
    /// The document retained by the tab list.
    let page: LocalHTMLPage
    /// What covers the page on each side.
    let insets: EdgeInsets

    var body: some View {
        HTMLTab(page: page).padding(insets)
    }
}
