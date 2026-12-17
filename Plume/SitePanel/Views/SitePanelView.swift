import SwiftUI

/// Native permission controls above the requesting document.
struct SitePanelView: View {
    /// Session choices belonging to the window's space.
    let model: SitePanelModel
    /// The currently displayed tab.
    let page: PageNavigation

    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still

    private var reduced: Bool {
        #if DEBUG
            CommandLine.arguments.contains("-uitest-reduced-permission")
        #else
            false
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.locationError {
                HStack {
                    Text("Location settings unavailable. Saved choices may return next time.")
                    Button("Retry") { model.retryLocation() }
                }.padding(Theme.gap).background(theme.surface, in: .rect(cornerRadius: Theme.indent))
            }
            if page.showingScripts, let site = page.scriptSite, let rules = page.scripts,
                model.prompt(for: page) == nil, page.panels.question == nil, page.panels.popup == nil
            {
                ScriptControls(page: page, rules: rules, site: site)
                    .padding(.horizontal)
                    .padding(.bottom, Theme.inset)
            }
            if let site = page.secureSite,
                model.hasChoices(for: site) || page.camera || page.microphone || page.locationSite != nil
            {
                HStack(spacing: Theme.space) {
                    if page.locationSite != nil { Label("Location allowed", systemImage: "location.fill") }
                    if page.camera { Label("Camera on", systemImage: "video.fill") }
                    if page.microphone { Label("Microphone on", systemImage: "mic.fill") }
                    Button("Reset site permissions") { model.reset(site) }
                }
                .font(Theme.body.weight(.semibold))
                .padding(.horizontal, Theme.indent)
                .padding(.vertical, Theme.gap)
                .background(theme.surface, in: .rect(cornerRadius: Theme.indent))
                .padding(.bottom, Theme.space)
                .layoutPriority(2)
                .zIndex(1)
            }
            if model.prompt(for: page) == nil, let entries = model.savedEntries(for: page) {
                ViewThatFits(in: .vertical) {
                    SavedPermissions(model: model, entries: entries)
                    ScrollView { SavedPermissions(model: model, entries: entries) }
                }
                .frame(maxHeight: Theme.decisions)
                .padding(.horizontal)
                .padding(Theme.gap)
                .background(theme.surface, in: .rect(cornerRadius: Theme.indent))
                .padding(.bottom, Theme.gap)
            }
            if let prompt = model.prompt(for: page) {
                QuestionCard {
                    DeviceQuestion(model: model, page: page, prompt: prompt)
                }
                .id(prompt.id)
                .transaction { if still || reduced { $0.disablesAnimations = true } }
            }
        }
        .foregroundStyle(theme.ink)
        .onAppear {
            model.attach(page)
            #if DEBUG
                model.simulatePermission(on: page)
            #endif
        }
        .onDisappear { model.detach(page) }
    }
}

#if DEBUG
    extension SitePanelView {
        /// Creates a local example of a question or a saved denial.
        ///
        /// - Parameters:
        ///   - long: Whether to use a long requesting host.
        ///   - denied: Whether to answer the question before display.
        ///   - camera: Whether to simulate an active camera during a microphone question.
        /// - Returns: The example with no hardware access.
        static func preview(long: Bool = false, denied: Bool = false, camera: Bool = false) -> Self {
            let page = PageNavigation()
            let model = SitePanelModel()
            model.attach(page)
            page.canAnswer = { true }
            page.camera = camera
            let frame = (long ? String(repeating: "subdomain.", count: 22) : "") + "calls.example"
            if let url = URL(string: "https://birds.example"), let address = WebAddress(url) {
                page.location = .web(address, secure: true)
                if let request = DeviceRequest(
                    location: page.location, origin: address.authority, frame: frame,
                    embedded: true, resource: camera ? .microphone : .both)
                {
                    model.request(request, on: page) { _ in }
                    if denied, let prompt = model.prompt(for: page) { model.answer(prompt, on: page, allow: false) }
                }
            }
            return Self(model: model, page: page)
        }
    }

    private extension SitePanelView {
        func narrowDocument() -> some View {
            padding(.top, Theme.outer)
                .frame(width: Theme.minimum.width - Theme.sidebar, height: Theme.minimum.height, alignment: .top)
                .background(Theme.canvas)
        }
    }

    #Preview("Question") { SitePanelView.preview().narrowDocument() }
    #Preview("Long requester") { SitePanelView.preview(long: true).narrowDocument() }
    #Preview("Denied") { SitePanelView.preview(denied: true).narrowDocument() }
    #Preview("Camera active") { SitePanelView.preview(camera: true).narrowDocument() }
    #Preview("Empty") { SitePanelView(model: SitePanelModel(), page: PageNavigation()).narrowDocument() }
#endif
