import SwiftUI

/// Opens the links that another window left for the space on screen, because that window has a call.
struct HandedLinks: ViewModifier {
    /// The shared spaces, absent in a private window.
    let directory: SpaceDirectory?
    /// The identity of this window in the directory.
    let window: UUID
    /// The space on screen.
    let space: UUID
    /// Whether the tabs of that space are there.
    let isReady: Bool
    @Environment(IncomingLinks.self) private var links: IncomingLinks?

    func body(content: Content) -> some View {
        content.onChange(of: isReady && directory?.handedLinks[space] != nil, initial: true) { _, isWaiting in
            guard isWaiting, let directory, let links else { return }
            // The usual checks follow, so a question in this window still comes first.
            links.pending += directory.takeLinks(for: space, in: window)
        }
    }
}
