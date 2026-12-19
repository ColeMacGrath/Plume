import Foundation

/// A top-level link and the gesture point captured before the original navigation was cancelled.
struct PreviewLink: Identifiable, Equatable {
    /// An ephemeral identity for one preview request.
    let id = UUID()
    /// A validated HTTPS destination.
    let address: WebAddress
    /// A presentation anchor measured from the top left, as fractions of the document.
    let point: CGPoint
}
