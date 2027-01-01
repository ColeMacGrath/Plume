#if DEBUG
    import SwiftUI

    /// One disposable document that connects production controls to local examples.
    struct SampleDocument: View {
        /// The example to present until the next replay.
        let screen: SampleScreen

        @Environment(\.plumeTheme) private var theme
        @State private var page = PageNavigation()
        @State private var model = SitePanelModel()
        @State private var sampleStore = WebKitStorage()
        @State private var restored = false
        @State private var blank = false
        @State private var stoppedAgain = false

        var body: some View {
            ZStack {
                theme.surface
                if restored {
                    Label("Page restored", systemImage: "checkmark.circle").font(Theme.title)
                } else if blank || screen == .empty {
                    StartPageView(
                        name: String(localized: "Personal"), pins: [], focusRequest: 0, select: { _, _ in },
                        actions: ShelfActions(move: { _, _ in }, remove: { _, _ in }, edit: { _ in }),
                        exit: ShelfExit()
                    ) { focus in
                        StartSearch(focus: focus, hasPins: false) { _ in
                            restored = true; return true
                        }
                    } backdrop: {
                        StartBackdrop()
                    }
                } else if screen == .upgrade, let offer = page.httpOffer {
                    HTTPWarning(page: page, cancel: { blank = true }, offer: offer)
                } else if screen == .drawings {
                    SceneGallery()
                } else if let result = SignInReturn(screen) {
                    SignInReturnPage(result: result)
                } else if screen == .file {
                    ScenePage(scene: .file, title: "Couldn’t open this HTML file") { EmptyView() }
                } else if screen == .notFound {
                    RecoveryPage(
                        reason: .notFound, retry: { restored = true }, back: { restored = true },
                        home: AddressInput.destination("birds.example"), openHome: { _ in restored = true })
                } else if screen == .terminated {
                    // The first try offers hardened browsing. When that stops too, only leaving is left.
                    RecoveryPage(
                        reason: .terminated, newTab: { blank = true },
                        stop: PageStop(isRepeated: stoppedAgain, harden: stoppedAgain ? nil : { true }),
                        reopen: stoppedAgain ? nil : { _ in stoppedAgain = true }, closeTab: { blank = true })
                } else if let reason = PageFailure(rawValue: screen.rawValue) {
                    RecoveryPage(reason: reason, retry: { restored = true }, newTab: { blank = true })
                } else if screen == .previous {
                    RecoveryPage(
                        reason: .unreachable, retry: { restored = true }, back: { restored = true },
                        previous: page.location)
                } else if screen == .loading {
                    LoadingPage(status: page)
                } else {
                    if screen == .camera {
                        // A busy picture behind the glass, like the page of a real website.
                        SceneDrawing(scene: .offline)
                            .scaleEffect(2, anchor: .topLeading)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .clipped()
                    } else {
                        SceneDrawing(scene: .offline).frame(maxWidth: VaneScene.space.width).opacity(0.35)
                    }
                    VStack(spacing: Theme.space) {
                        SiteIdentity(location: page.location)
                            .padding(Theme.inset)
                            .background(theme.field, in: Capsule())
                        SitePanelView(model: model, page: page)
                        if page.showingScripts, let site = page.scriptSite, let rules = page.scripts {
                            ScriptControls(page: page, rules: rules, site: site, permissions: model)
                                .background(.regularMaterial, in: .rect(cornerRadius: Theme.cardRadius))
                        }
                        PagePanel(page: page) { _ in restored = true }
                        if screen == .system, model.hasChoices(for: "birds.example") {
                            ContentUnavailableView {
                                Label(
                                    "Plume allowed this site. Your Mac still blocks the camera.",
                                    systemImage: "video.slash"
                                )
                                .lineLimit(nil)
                            } description: {
                                Text("Check Camera in System Settings under Privacy & Security.")
                            }
                        }
                    }
                    .padding(Theme.space)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .modifier(
                QuestionStage(
                    asking: model.prompt(for: page) != nil || page.panels.question != nil || page.panels.popup != nil)
            )
            .onAppear(perform: configure)
            .onDisappear {
                model.detach(page)
                page.reset()
            }
        }

        private func configure() {
            guard let address = AddressInput.destination("birds.example") else { return }
            page.location = .web(address, secure: screen != .insecure)
            page.canAnswer = { true }
            let site = address.authority
            model.attach(page)
            switch screen {
            case .loading: page.progress = 0.44
            case .scripts:
                let rules = ScriptPolicy.preview(available: true, failure: nil)
                rules.set(site, allow: false)
                page.privacyStore = sampleStore
                page.scripts = rules
                page.showingScripts = true
            case .popup: page.panels.offer(from: site, url: URL(string: "https://notes.example"))
            case .alert: message(.alert, text: "A new field guide is ready.")
            case .confirm: message(.confirm, text: "Open the field guide?")
            case .reply: message(.prompt(""), text: "Name this observation.")
            case .long:
                let text = String(localized: "Look for the small shorebirds beside the water. ")
                page.panels.ask(site: site, kind: .alert, message: String(repeating: text, count: 12)) { _ in }
            case .upgrade:
                page.failure = .unreachable
                // plume-allow: Reserved offline name for a native warning with no networking.
                page.httpOffer = AddressInput.destination("http://archive.local")?.upgrade
                page.httpExceptions = HTTPExceptions()
                page.replacePage = { _ in restored = true }
            case .leave: page.panels.ask(site: site, kind: .leave, message: "") { _ in }
            case .signIn: page.panels.ask(site: site, kind: .signIn(retry: true), message: "") { _ in }
            case .camera, .microphone, .embedded, .location, .denied, .system, .active:
                request(site: site)
            default: break
            }
        }

        private func message(_ kind: PageQuestion.Kind, text: LocalizedStringResource) {
            page.panels.ask(site: "birds.example", kind: kind, message: String(localized: text)) { _ in }
        }

        private func request(site: String) {
            let resource: DeviceRequest.Resource =
                switch screen {
                case .microphone: .microphone
                case .embedded: .both
                case .location: .location
                default: .camera
                }
            let frame = screen == .embedded ? String(repeating: "subdomain.", count: 19) + "calls.example" : site
            guard
                let request = DeviceRequest(
                    location: page.location, origin: site, frame: frame, embedded: screen == .embedded,
                    resource: resource)
            else { return }
            model.request(request, on: page) { _ in }
            guard let prompt = model.prompt(for: page) else { return }
            switch screen {
            case .denied: model.answer(prompt, on: page, allow: false)
            case .system, .active:
                model.answer(prompt, on: page, allow: true)
                if screen == .active {
                    page.authorize(request)
                    page.camera = true
                }
            default: break
            }
        }
    }

    #Preview("Camera") {
        SampleDocument(screen: .camera)
            .frame(width: Theme.minimum.width, height: Theme.minimum.height)
            .preferredColorScheme(.light)
    }
    #Preview("Long") {
        SampleDocument(screen: .embedded)
            .frame(width: Theme.minimum.width, height: Theme.minimum.height)
            .preferredColorScheme(.dark)
    }
    #Preview("Blank") { SampleDocument(screen: .empty) }
    #Preview("Offline") { SampleDocument(screen: .offline) }

    private extension SignInReturn {
        /// Finds the result that an example shows.
        ///
        /// - Parameter screen: The example.
        init?(_ screen: SampleScreen) {
            switch screen {
            case .sent: self = .delivered
            case .declined: self = .declined
            case .unanswered: self = .unanswered
            case .returnBlocked: self = .blocked
            default: return nil
            }
        }
    }
#endif
