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

    /// Identity of the requesting device panel from the owning window.
    var deviceQuestion: UUID? = nil
    /// Space occupied by a floating sidebar when a question arrives.
    var questionInset: CGFloat = 0
    @Environment(\.documentInset) private var documentInset
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var statusHeight: CGFloat = 0
    @State private var shielding = false

    /// Native site controls supplied by the window.
    @ViewBuilder let panel: () -> Panel

    private var visible: Bool { model.phase == .ready && model.navigation.failure == nil }

    private var repeatRequest: (() -> Void)? {
        guard model.navigation.retryAddress != nil else { return nil }
        return { model.retryFailure() }
    }

    var body: some View {
        let panels = model.navigation.panels
        let asking = deviceQuestion != nil || panels.question != nil || panels.popup != nil
        VStack(spacing: 0) {
            if model.navigation.video.presenting {
                HStack {
                    SiteIdentity(location: model.navigation.location)
                    Button("Exit full screen (Esc)") { model.navigation.video.end() }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(Theme.gap)
                .padding(.leading, Theme.trafficLights)
                .background(theme.surface)
            }
            ZStack {
                if model.phase == .failed {
                    Theme.page
                } else {
                    // Keep the host still so WebKit paints the new origin and width together.
                    PageView(model: model, covered: covered, shielded: asking || shielding, inset: documentInset)
                        .padding(.leading, -documentInset)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible && !asking && !shielding)
            .disabled(asking || shielding)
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
            .background(Theme.page)
            .overlay {
                if asking || shielding {
                    Rectangle()
                        .fill(theme.shade)
                        .opacity(asking ? 1 : 0)
                        .animation(still ? nil : .easeOut(duration: Theme.questionFade), value: asking)
                        .contentShape(Rectangle())
                        .onTapGesture {}
                        .accessibilityHidden(true)
                }
            }
            .padding(.top, asking ? 0 : statusHeight)
            .overlay(alignment: .topLeading) {
                VStack(spacing: 0) {
                    panel()
                    if let openChild {
                        PagePanel(page: model.navigation, open: openChild)
                    }
                }
                .padding(.leading, asking ? questionInset : 0)
                .padding(.top, asking || model.navigation.showingScripts ? Theme.outer : 0)
                .frame(maxWidth: .infinity, alignment: asking ? .leading : .center)
                .background(asking ? Color.clear : Theme.canvas)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    asking ? 0 : proxy.size.height
                } action: { height in
                    statusHeight = height
                }
            }
        }
        #if DEBUG
            .onChange(of: visible, initial: true) {
                if visible, CommandLine.arguments.contains("-uitest-sidebar"),
                    CommandLine.arguments.contains("-uitest-question"),
                    case .web(let address, _) = model.navigation.location,
                    address.authority == "tidewater.example"
                {
                    panels.ask(site: address.authority, kind: .leave, message: "") { _ in }
                }
            }
        #endif
        .task(id: asking) {
            if asking {
                shielding = true
            } else if shielding {
                do { try await Task.sleep(for: Theme.shieldDelay) } catch { return }
                if !Task.isCancelled { shielding = false }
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
