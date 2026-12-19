import SwiftUI

/// Embeds the extension’s own controls beneath Plume’s trusted heading.
struct OptionsDocument: NSViewRepresentable {
    /// The verified provider document for the selected space.
    let options: ExtensionOptions

    func makeNSView(context: Context) -> NSView { options.content }

    func updateNSView(_ view: NSView, context: Context) {
        view.isHidden = options.unavailable
    }
}
