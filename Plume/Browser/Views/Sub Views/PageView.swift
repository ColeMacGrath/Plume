import SwiftUI

/// The borrowed page, sized by SwiftUI.
struct PageView: NSViewRepresentable {
    /// The tab that lends the page.
    let model: BrowserModel
    /// Whether the window is asking for a decision in place of the web content.
    var covered = false

    func makeNSView(context: Context) -> NSView {
        model.navigation.makeFullScreenNotice = { site, secure, exit in
            let notice = NSHostingView(rootView: FullScreenNotice(site: site, secure: secure, exit: exit))
            notice.setAccessibilityLabel(String(localized: "Website full screen"))
            return notice
        }
        return model.open()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.isHidden = covered || model.navigation.failure != nil || model.phase == .failed
    }
}
