import SwiftUI

/// The system’s own way to share an address or a file.
struct ShareSheet: UIViewControllerRepresentable {
    /// What to share.
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
