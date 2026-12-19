import SwiftUI

/// Hosts one temporary document while its native authority remains above it.
struct PeekDocument: NSViewRepresentable {
    /// The owner of the borrowed view.
    let model: PeekModel

    func makeNSView(context: Context) -> NSView { model.open() }

    func updateNSView(_ view: NSView, context: Context) {
        view.isHidden = model.closed || model.unavailable || model.page.failure != nil
    }
}
