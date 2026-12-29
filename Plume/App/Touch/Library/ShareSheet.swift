// plume-allow: SwiftUI’s ShareLink can’t offer Add to Home Screen for a page.
import SwiftUI

/// The system’s own way to share an address or a file.
struct ShareSheet: UIViewControllerRepresentable {
    /// What to share.
    let url: URL
    /// The page behind the address, which lets iOS offer Add to Home Screen.
    var page: Any?

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url] + (page.map { [$0] } ?? []), applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
