import SwiftUI

/// Native permission controls immediately below the committed address.
struct SitePanelView: View {
    /// Session choices belonging to the window's space.
    let model: SitePanelModel
    /// The currently displayed tab.
    let page: PageNavigation

    @Environment(\.accessibilityReduceTransparency) private var opaque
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
                }.padding(8)
            }
            if page.showingScripts, let site = page.scriptSite, let rules = page.scripts,
                model.prompt(for: page) == nil, page.panels.question == nil, page.panels.popup == nil
            {
                ScriptControls(page: page, rules: rules, site: site)
                    .padding(.horizontal)
                    .padding(.bottom, 10)
            }
            if let site = page.secureSite,
                model.hasChoices(for: site) || page.camera || page.microphone || page.locationSite != nil
            {
                HStack {
                    if page.locationSite != nil { Label("Location allowed", systemImage: "location.fill") }
                    if page.camera { Label("Camera on", systemImage: "video.fill") }
                    if page.microphone { Label("Microphone on", systemImage: "mic.fill") }
                    Button("Reset site permissions") { model.reset(site) }
                }
                .padding(.bottom, 8)
                .layoutPriority(2)
            }
            if model.prompt(for: page) == nil, let entries = model.savedEntries(for: page) {
                ViewThatFits(in: .vertical) {
                    SavedPermissions(model: model, entries: entries)
                    ScrollView { SavedPermissions(model: model, entries: entries) }
                }
                .frame(maxHeight: 64)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            if let prompt = model.prompt(for: page) {
                ViewThatFits(in: .vertical) {
                    DeviceQuestion(model: model, page: page, prompt: prompt)
                    ScrollView {
                        DeviceQuestion(model: model, page: page, prompt: prompt)
                    }
                }
                .id(prompt.id)
                .frame(maxHeight: prompt.request.resource == .location ? 260 : 170)
                .layoutPriority(1)
                .padding(16)
                .frame(maxWidth: 420)
                .background(
                    opaque || reduced ? Color(nsColor: .textBackgroundColor) : .clear,
                    in: RoundedRectangle(cornerRadius: 20)
                )
                .glassEffect(opaque || reduced ? .identity : .regular, in: RoundedRectangle(cornerRadius: 20))
                .transaction { if still || reduced { $0.disablesAnimations = true } }
                .padding(.horizontal)
                .padding(.bottom, 10)
            }
        }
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
        /// - Returns: The example with no hardware access.
        static func preview(long: Bool = false, denied: Bool = false) -> Self {
            let page = PageNavigation()
            let model = SitePanelModel()
            model.attach(page)
            page.canAnswer = { true }
            let frame = (long ? String(repeating: "subdomain.", count: 22) : "") + "calls.example"
            if let url = URL(string: "https://birds.example"), let address = WebAddress(url) {
                page.location = .web(address, secure: true)
                if let request = DeviceRequest(
                    location: page.location, origin: address.authority, frame: frame,
                    embedded: true, resource: .both)
                {
                    model.request(request, on: page) { _ in }
                    if denied, let prompt = model.prompt(for: page) { model.answer(prompt, on: page, allow: false) }
                }
            }
            return Self(model: model, page: page)
        }
    }

    #Preview("Question") { SitePanelView.preview() }
    #Preview("Long requester") { SitePanelView.preview(long: true) }
    #Preview("Denied") { SitePanelView.preview(denied: true) }
#endif
