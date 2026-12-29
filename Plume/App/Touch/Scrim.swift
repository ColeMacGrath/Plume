import SwiftUI

/// Darkens the page a little behind an open strip or card.
///
/// A tap on it closes them.
struct Scrim: View {
    /// The window.
    let stage: Stage

    var body: some View {
        Color.black
            .opacity(stage.card != nil ? 0.22 : stage.isStripOpen ? 0.12 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        // Only there while it does something, so it never stands between a page and VoiceOver.
        if stage.card != nil || stage.strip?.isSticky == true {
            Button {
                stage.closeCard(); stage.closeStrip()
            } label: {
                Color.clear.contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview(prepare: { $0.card = .more }) { Scrim(stage: $0) }
    }
#endif
