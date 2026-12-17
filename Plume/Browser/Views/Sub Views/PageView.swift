import SwiftUI

/// The borrowed page, sized by SwiftUI.
struct PageView: NSViewRepresentable {
    /// The tab that lends the page.
    let model: BrowserModel

    func makeNSView(context: Context) -> NSView {
        model.open()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.isHidden = model.navigation.failure != nil || model.phase == .failed
    }
}
