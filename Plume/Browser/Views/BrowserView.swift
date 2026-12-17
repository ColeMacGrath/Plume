import SwiftUI

/// A window's page area, covered until the first load finishes.
struct BrowserView<Panel: View>: View {
    /// The page and its loading state.
    let model: BrowserModel
    /// Whether an application decision covers the browser.
    var covered = false
    /// The window action that replaces a failed page, absent in previews.
    var retry: (() -> Void)? = nil

    /// A window action for a confirmed child destination.
    var openChild: ((WebAddress) -> Void)? = nil

    /// Native site controls supplied by the window.
    @ViewBuilder let panel: () -> Panel

    private var visible: Bool { model.phase == .ready && model.navigation.failure == nil }

    private var repeatRequest: (() -> Void)? {
        guard model.navigation.retryAddress != nil else { return nil }
        return { model.retryFailure() }
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.navigation.video.presenting {
                HStack {
                    SiteIdentity(location: model.navigation.location)
                    Button("Exit full screen (Esc)") { model.navigation.video.end() }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(8)
            } else {
                AddressBar(model: model)
                    .disabled(model.phase != .ready)
            }
            panel()
            if let openChild {
                PagePanel(page: model.navigation, open: openChild)
            }
            Divider()
            ZStack {
                if model.phase == .failed {
                    Color.clear
                } else {
                    PageView(model: model, covered: covered)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
            .overlay {
                if let picture = model.picture {
                    Image(nsImage: picture)
                        .resizable()
                        .scaledToFit()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .task { await model.expirePicture() }
                } else if model.phase == .failed {
                    RecoveryPage(reason: model.navigation.failure ?? .unavailable, retry: retry)
                } else if let reason = model.navigation.failure {
                    RecoveryPage(
                        reason: reason, retry: repeatRequest,
                        back: { model.returnToPage() })
                }
            }
        }
        .onDisappear {
            model.navigation.video.end()
            model.navigation.dismissPanels()
        }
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
