import SwiftUI

extension EnvironmentValues {
    /// Space the window reserves at the left edge of the live document.
    @Entry var documentInset: CGFloat = 0
}

/// The borrowed page, sized by SwiftUI.
struct PageView: NSViewRepresentable {
    /// The tab that lends the page.
    let model: BrowserModel
    /// Whether the window is asking for a decision in place of the web content.
    var covered = false
    /// Whether a native decision temporarily owns the accessible reading order.
    var shielded = false
    /// Width covered by window controls in the page’s coordinate space.
    var inset: CGFloat = 0

    func makeNSView(context: Context) -> NSView {
        model.navigation.makeFullScreenNotice = { site, secure, exit in
            let notice = NSHostingView(rootView: FullScreenNotice(site: site, secure: secure, exit: exit))
            notice.setAccessibilityLabel(String(localized: "Website full screen"))
            return notice
        }
        return model.open()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let document = nsView as? any ShieldedPage
        document?.shielded = shielded
        document?.leadingInset = inset
        nsView.isHidden =
            covered || model.navigation.failure != nil || model.phase == .failed
            || (shielded && document == nil)
    }
}
