import SwiftUI
import WebKit

/// Shows a web view that an experiment owns.
struct LabWebView: NSViewRepresentable {
    /// The web view to show.
    ///
    /// The experiment creates it and keeps it.
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView { webView }

    func updateNSView(_ webView: WKWebView, context: Context) {}
}
