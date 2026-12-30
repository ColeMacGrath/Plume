import SwiftUI

/// A window's page area, covered until the first load finishes.
struct BrowserView<Panel: View>: View {
    /// The page and its loading state.
    let model: BrowserModel
    /// Whether an application decision covers the browser.
    var covered = false
    /// Prevents interaction while the shelf sheet hands off to the document.
    var inTransit = false
    /// The window action that replaces a failed page, absent in previews.
    var retry: (() -> Void)? = nil

    /// Opens a fresh tab after an unrecoverable error.
    var newTab: (() -> Void)? = nil

    /// Closes this tab after its page stopped.
    var closeTab: (() -> Void)? = nil

    /// Opens the feather game from a page that can’t load.
    var play: (() -> Void)? = nil

    /// Opens Proxy & Kill Switch settings when a proxy block occurs.
    var openProxySettings: (() -> Void)? = nil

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
    @Environment(\.appearsActive) private var active

    #if !PLUME_STORE
        private var recoveryEndpoint: UUID? {
            guard active, !covered, !inTransit, model.phase != .loading else { return nil }
            return model.navigation.recoveryEndpoint
        }

        private var portAnswered: Bool {
            let page = model.navigation
            guard let controller = page.proxyController else { return false }
            let endpoint =
                page.proxyDecision.forcedEndpoint
                ?? page.retryAddress.flatMap {
                    controller.decision(for: $0.url, spaceID: page.proxySpaceID).forcedEndpoint
                }
            guard let endpoint, case .reachable = controller.probeStates[endpoint.id] else { return false }
            return true
        }

        private var proxyReturned: Bool {
            guard let id = recoveryEndpoint, case .reachable = model.navigation.proxyController?.probeStates[id]
            else { return false }
            return true
        }
    #else
        private let portAnswered = false
    #endif

    private var routing: (() -> Void)? {
        #if PLUME_STORE
            nil
        #else
            openProxySettings ?? model.navigation.openProxySettings
        #endif
    }

    /// Native site controls supplied by the window.
    @ViewBuilder let panel: () -> Panel

    private var visible: Bool {
        model.phase == .ready && model.navigation.failure == nil && model.navigation.signInReturn == nil
    }

    private var reviewHTTP: (() -> Void)? {
        let page = model.navigation
        guard let review = page.routerReview else { return nil }
        return {
            guard page.routerReview == review, !page.passive,
                !page.previewOnly, !page.isLoading, page.finishAuthentication == nil, page.externalCallback == nil
            else { return }
            page.httpOffer = review
        }
    }

    private var usedChromium: Bool {
        #if PLUME_STORE
            false
        #else
            model.navigation.engine == .chromium
        #endif
    }

    private var repeatRequest: (() -> Void)? {
        guard model.navigation.retryAddress != nil else { return nil }
        return { model.retryFailure() }
    }

    var body: some View {
        let floating = model.navigation.video.floatingSite != nil
        let panels = model.navigation.panels
        let inspecting = model.navigation.showingScripts && model.navigation.siteDetailsSite != nil
        let asking =
            model.navigation.showingAlerts || deviceQuestion != nil || panels.question != nil || panels.popup != nil
            || panels.heldApp != nil
        let overlay = asking || inspecting
        VStack(spacing: 0) {
            if model.outputFailed && !asking {
                HStack {
                    Text("Couldn’t finish printing or saving. Check the page and try again.")
                    Button("Dismiss") { model.outputFailed = false }
                }
                .padding(.leading, Theme.trafficLights)
                .padding(Theme.gap)
                .background(theme.surface)
            }
            if model.finder.visible && visible && !asking && !covered && !inTransit
                && !model.navigation.isLoading && !model.navigation.showingScripts
                && !model.navigation.video.presenting && model.navigation.exitWebsite == nil
            {
                FindBar(finder: model.finder, page: model.navigation)
                    .padding(.leading, documentInset == 0 ? Theme.trafficLights : 0)
                    .onDisappear { model.takeInput() }
            }
            ZStack {
                if model.phase == .failed {
                    Theme.page
                } else {
                    // Keep the host still so WebKit paints the new origin and width together.
                    PageView(
                        model: model, covered: covered, shielded: floating || asking || shielding || inTransit,
                        inset: documentInset
                    )
                    // WebKit offsets its viewport internally. Chromium needs the actual unobscured frame.
                    .padding(.leading, model.navigation.engine == .webKit ? -documentInset : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible && !asking && !shielding && !floating)
            .disabled(asking || shielding || floating)
            .accessibilityHidden(true, isEnabled: !visible || floating || inTransit)
            .overlay {
                #if DEBUG
                    if floating && CommandLine.arguments.contains("-preview-floating") {
                        SceneDrawing(scene: .offline).frame(maxWidth: VaneScene.space.width)
                    }
                #endif
                if let result = model.navigation.signInReturn {
                    SignInReturnPage(result: result)
                } else if let picture = model.picture {
                    Image(nsImage: picture)
                        .resizable()
                        .scaledToFit()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .task { await model.expirePicture() }
                } else if let offer = model.navigation.currentHTTPVisit {
                    HTTPWarning(
                        page: model.navigation,
                        cancel: {
                            if model.navigation.routerReview != nil { return }
                            if model.phase == .failed { newTab?() } else { model.returnToPage() }
                        }, offer: offer
                    )
                    .id(offer.plain)
                } else if model.phase == .failed {
                    RecoveryPage(
                        reason: model.navigation.failure ?? .unavailable, retry: retry, newTab: newTab,
                        openProxySettings: routing,
                        proxy: model.navigation.proxyDecision, portAnswered: portAnswered,
                        connection: model.navigation.connectionFailure, reviewHTTP: reviewHTTP,
                        missingHTTPS: model.navigation.missingHTTPS,
                        home: model.navigation.missingSite, openHome: model.openSite, openLink: openChild,
                        stop: model.navigation.stop, reopen: model.canReopen ? { model.reopen($0) } : nil,
                        usedChromium: usedChromium, closeTab: closeTab, play: play)
                } else if let reason = model.navigation.failure {
                    RecoveryPage(
                        reason: reason, retry: repeatRequest,
                        back: { model.returnToPage() },
                        openProxySettings: routing,
                        proxy: model.navigation.proxyDecision, portAnswered: portAnswered,
                        previous: model.navigation.location,
                        connection: model.navigation.connectionFailure, reviewHTTP: reviewHTTP,
                        missingHTTPS: model.navigation.missingHTTPS,
                        home: model.navigation.missingSite, openHome: model.openSite, openLink: openChild, play: play)
                } else if model.phase == .loading {
                    LoadingPage(status: model.navigation)
                }
            }
            .task(id: model.navigation.routerReview?.site) { await model.navigation.openSavedHTTPVisit() }
            .overlay(alignment: .topLeading) {
                if visible, !overlay, !covered, !inTransit, !floating, let site = model.navigation.secureSite {
                    LoginSuggestions(login: model.navigation.login, site: site)
                }
            }
            .animation(still ? nil : .easeOut(duration: Theme.questionOpen), value: model.navigation.login.field)
            .overlay(alignment: .topTrailing) {
                if visible, !overlay, !covered, !inTransit, !floating, let item = model.navigation.login.draft {
                    SaveLogin(item: item, login: model.navigation.login)
                        .frame(maxWidth: Theme.message, alignment: .trailing)
                        .padding(.top, Theme.space)
                        .transition(
                            OpacityTransition().combined(
                                with: OffsetTransition(CGSize(width: 0, height: still ? 0 : -Theme.gap)))
                        )
                        .id(item.id)
                }
                #if !PLUME_STORE
                    if visible, model.navigation.login.draft == nil, !overlay, !covered, !inTransit, !floating,
                        let site = model.navigation.playback.site
                    {
                        ProtectedPlayback(browser: model, site: site)
                            .frame(maxWidth: Theme.message, alignment: .trailing)
                            .padding(.top, Theme.space)
                            .transition(
                                OpacityTransition().combined(
                                    with: OffsetTransition(CGSize(width: 0, height: still ? 0 : -Theme.gap)))
                            )
                            .id(site)
                    }
                #endif
            }
            .animation(still ? nil : .snappy, value: model.navigation.login.draft)
            #if !PLUME_STORE
                .animation(still ? nil : .snappy, value: model.navigation.playback.site)
            #endif
            .background(Theme.page)
            .overlay(alignment: .top) {
                if !floating && model.navigation.video.presenting {
                    FullScreenControls(exit: { model.navigation.video.end() }) {
                        HStack {
                            SiteIdentity(location: model.navigation.location)
                            Button("Exit full screen (Esc)") { model.navigation.video.end() }
                                .keyboardShortcut(.cancelAction)
                                .buttonStyle(.glass)
                        }
                        .padding(Theme.gap)
                    }
                    .padding(.top, Theme.inset)
                }
            }
            .overlay(alignment: .top) {
                if (visible || model.picture != nil) && !floating {
                    LoadProgress(status: model.navigation)
                }
            }
            .overlay(alignment: .top) {
                if visible && !overlay && !covered && !inTransit && !floating {
                    PullDrop(pull: model.navigation.pull)
                }
            }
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
            .padding(.top, overlay ? 0 : statusHeight)
            .overlay(alignment: .topLeading) {
                VStack(spacing: 0) {
                    panel()
                    if let openChild {
                        PagePanel(page: model.navigation, open: openChild)
                    }
                }
                .padding(.leading, overlay ? questionInset : 0)
                .padding(.top, asking || model.navigation.showingScripts ? Theme.outer : 0)
                .frame(maxWidth: .infinity, alignment: overlay ? .leading : .center)
                .background(overlay ? Color.clear : Theme.canvas)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    overlay ? 0 : proxy.size.height
                } action: { height in
                    statusHeight = height
                }
            }
            .modifier(QuestionStage(asking: asking))
        }
        #if DEBUG
            .onChange(of: visible, initial: true) {
                if visible, CommandLine.arguments.contains("-preview-find") {
                    model.finder.show()
                    model.finder.text = "feathers"
                }
                if visible, CommandLine.arguments.contains("-uitest-sidebar"),
                    CommandLine.arguments.contains("-uitest-question"),
                    case .web(let address, _) = model.navigation.location,
                    address.authority == "tidewater.example"
                {
                    let signIn = CommandLine.arguments.contains("-uitest-signin")
                    panels.ask(
                        site: address.authority, kind: signIn ? .signIn(retry: false) : .leave, message: ""
                    ) { _ in }
                }
            }
        #endif
        #if !PLUME_STORE
            .task(id: recoveryEndpoint) {
                guard let id = recoveryEndpoint, let controller = model.navigation.proxyController else { return }
                // A short, finite recovery window. Reactivation and Settings can also signal a restart.
                for delay in [1, 3, 10, 30] {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    guard !Task.isCancelled, recoveryEndpoint == id, !proxyReturned else { return }
                    if case .reachable = await controller.probeEndpoint(id) { return }
                }
            }
            .onChange(of: proxyReturned, initial: true) {
                guard proxyReturned, model.navigation.takeProxyRetry() else { return }
                if model.phase == .failed { retry?() } else { model.retryFailure() }
            }
        #endif
        .task(id: model.output) { await model.presentOutput() }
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
