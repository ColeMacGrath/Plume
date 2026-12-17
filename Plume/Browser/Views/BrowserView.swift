import SwiftUI

/// A window's page area, covered until the first load finishes.
struct BrowserView: View {
    /// The page and its loading state.
    let model: BrowserModel

    var body: some View {
        VStack(spacing: 0) {
            AddressBar(model: model)
                .disabled(model.phase != .ready)
            Divider()
            PageView(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(model.phase == .ready ? 1 : 0)
                .allowsHitTesting(model.phase == .ready)
                .accessibilityHidden(model.phase != .ready)
                .overlay {
                    if model.phase == .failed {
                        Text(
                            "This page couldn’t open. Press Command-N to try again in a new window.",
                            comment: "Shown when the saved page fails to load.")
                    }
                }
        }
    }
}

#if DEBUG
    #Preview("Article") {
        BrowserView(model: FakePage.preview("Flight feathers"))
    }

    #Preview("Long page") {
        BrowserView(model: FakePage.preview(String(repeating: "Flight feathers ", count: 200)))
    }

    #Preview("Empty") {
        BrowserView(model: FakePage.preview())
    }

    #Preview("Loading") {
        BrowserView(model: FakePage.preview(phase: .loading))
    }

    #Preview("Error") {
        BrowserView(model: FakePage.preview(phase: .failed))
    }
#endif
