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
            if let site = page.secureSite, page.showsDeviceAccess, model.prompt(for: page) != nil {
                PermissionIndicators(page: page) { model.reset(site) }
                    .font(Theme.body.weight(.semibold))
                    .padding(.horizontal, Theme.inset)
                    .padding(.vertical, Theme.compact)
                    .background(theme.surface, in: Capsule())
                    .padding(.bottom, Theme.gap)
                    .layoutPriority(2)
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
        #if DEBUG
            .task {
                guard CommandLine.arguments.contains("-uitest-narrow"),
                    CommandLine.arguments.contains("-uitest-permission")
                else { return }
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled else { return }
                NSApplication.shared.keyWindow?.setContentSize(Theme.minimum)
            }
        #endif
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
