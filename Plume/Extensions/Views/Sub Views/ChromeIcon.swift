import SwiftUI

/// Shows the icon from a verified Chrome extension package.
struct ChromeIcon: View {
    /// The image file from the package, still drawn as untrusted data.
    let data: Data?
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: "puzzlepiece.extension").font(.title2).foregroundStyle(.secondary)
            }
        }
        .frame(width: Theme.badge, height: Theme.badge)
        .accessibilityHidden(true)
        // Decoding happens in the sandboxed image service, never in Plume.
        .task(id: data) { image = await data.asyncMap { await IsolatedImage.preview.image($0) } }
    }
}

extension Optional {
    fileprivate func asyncMap<Value>(_ work: (Wrapped) async -> Value?) async -> Value? {
        guard let self else { return nil }
        return await work(self)
    }
}
