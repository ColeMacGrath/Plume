import SwiftUI

/// A window's page area, covered until the first load finishes.
struct BrowserView<Panel: View>: View {
    /// The page and its loading state.
    let model: BrowserModel
    /// The window action that replaces a failed page, absent in previews.
    var retry: (() -> Void)? = nil

    /// A window action for a confirmed child destination.
    var openChild: ((WebAddress) -> Void)? = nil

    /// Native site controls supplied by the window.
    @ViewBuilder let panel: () -> Panel

    var body: some View {
        VStack(spacing: 0) {
            AddressBar(model: model)
                .disabled(model.phase != .ready)
            panel()
            if let openChild {
                PagePanel(page: model.navigation, open: openChild)
            }
            Divider()
            PageView(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(model.phase == .ready ? 1 : 0)
                .allowsHitTesting(model.phase == .ready)
                .accessibilityHidden(model.phase != .ready)
                .overlay {
                    if let picture = model.picture {
                        Image(nsImage: picture)
                            .resizable()
                            .scaledToFit()
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                            .task { await model.expirePicture() }
                    } else if model.phase == .failed {
                        VStack {
                            Text("This page couldn’t open.", comment: "Shown when the saved page fails to load.")
                            if let retry {
                                Button("Try again", action: retry)
                            }
                        }
                    }
                }
        }
        .onDisappear { model.navigation.dismissPanels() }
    }
}

#if DEBUG
    #Preview("Article") {
        BrowserView(model: FakePage.preview("Flight feathers")) { EmptyView() }
    }

    #Preview("Long page") {
        BrowserView(model: FakePage.preview(String(repeating: "Flight feathers ", count: 200))) { EmptyView() }
    }

    #Preview("Empty") {
        BrowserView(model: FakePage.preview()) { EmptyView() }
    }

    #Preview("Loading") {
        BrowserView(model: FakePage.preview(phase: .loading)) { EmptyView() }
    }

    #Preview("Error") {
        BrowserView(model: FakePage.preview(phase: .failed)) { EmptyView() }
    }
#endif
