import SwiftUI
// plume-allow: the system’s own copy of a page is a UIView, and SwiftUI has no view for it.
import UIKit

/// The system’s copy of a page.
struct SnapshotView: UIViewRepresentable {
    /// The picture.
    let picture: UIView

    func makeUIView(context: Context) -> UIView { picture }
    func updateUIView(_ view: UIView, context: Context) {}
}
