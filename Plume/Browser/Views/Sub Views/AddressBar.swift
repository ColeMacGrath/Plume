import SwiftUI

/// Native navigation controls that keep the displayed site separate from typed input.
struct AddressBar<Actions: View>: View {
    /// The browser receiving the user's commands.
    @Bindable var model: BrowserModel
    /// Whether the window allows sharing a clean link with another app.
    var sharing = true
    /// Whether this site has a saved device choice in the current space.
    var remembered = false
    /// Whether the header has room for only one permission icon.
    var narrow = false
    /// Tells the window to keep the address visible during keyboard input.
    var onEdit: (Bool) -> Void = { _ in }
    /// Whether this field is being created by the address shortcut.
    var editOnAppearance = false
    /// Identifies repeated menu requests while the bar remains on screen.
    var editRequest = 0
    /// Returns to the originating shelf only at the beginning of page history.
    var returnToShelf: (() -> Void)?
    /// Follows a drag of the page out of its address, with nil once the drag ended without a place.
    var carry: ((CGPoint?, _ ended: Bool) -> Void)?
    /// Takes words that mean something to Plume itself, before the text becomes an address or a search.
    var intercept: (String) -> Bool = { _ in false }
    /// Optional extension actions supplied by the window for this space.
    @ViewBuilder let actions: () -> Actions
    @State private var selection: TextSelection?
    @State private var originalAddress: String?
    @State private var rejected = false
    /// Stays set until the click that ends a drag is over, so that click doesn’t edit the address.
    @State private var carried = false
    @GestureState private var carrying = false
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @FocusState private var editing: Bool

    private var showingSite: Bool {
        guard !editing, model.draft.isEmpty, model.phase != .failed else { return false }
        if case .web = model.navigation.location { return true }
        return false
    }

    private var siteIcon: some View {
        TabIcon(badge: model.navigation.decoration, site: site, side: Theme.margin)
            .contentShape(Rectangle())
    }

    private var site: String? {
        guard case .web(let address, _) = model.navigation.location else { return nil }
        return address.authority
    }

    #if !PLUME_STORE
        private var proxyBadgeSymbol: String {
            if case .blocked = model.navigation.proxyDecision { return "shield.slash.fill" }
            return "network.badge.shield.half.filled"
        }

        private var proxyBadgeColor: Color {
            if case .blocked = model.navigation.proxyDecision {
                return theme.dark
                    ? Color(.sRGB, red: 1.0, green: 0.48, blue: 0.48)
                    : Color(.sRGB, red: 0.68, green: 0.08, blue: 0.08)
            }
            return theme.accent
        }

        private var proxyBadgeLabel: LocalizedStringResource {
            if case .blocked = model.navigation.proxyDecision { return "Blocked by Proxy Kill Switch" }
            return "Proxied · Kill switch armed"
        }

        private var proxyBadgeHelp: String {
            switch model.navigation.proxyDecision {
            case .proxy(let endpoint, _):
                return String(localized: "Proxied via \(endpoint.name) (\(endpoint.displayAddress)) · Fail-closed")
            case .blocked:
                return String(localized: "Blocked by Proxy Kill Switch")
            case .localIntercept(let endpoint):
                return String(localized: "Local intercept via \(endpoint.name)")
            case .direct:
                return String(localized: "Direct connection")
            }
        }
    #endif

    /// Lifts the page out of its address, for a split.
    ///
    /// Nothing leaves the app, unlike with a system drag.
    private var lift: some Gesture {
        DragGesture(minimumDistance: Theme.gap, coordinateSpace: .global)
            .updating($carrying) { _, state, _ in state = true }
            .onChanged { sample in
                carried = true
                carry?(sample.location, false)
            }
            .onEnded { carry?($0.location, true) }
    }

    private func editAddress() {
        guard !carried else { return }
        rejected = false
        if case .web(let address, _) = model.navigation.location {
            originalAddress = address.url.absoluteString
        } else {
            originalAddress = model.openingAddress?.url.absoluteString
        }
        model.draft = originalAddress ?? ""
        editing = true
        selection = TextSelection(range: model.draft.startIndex..<model.draft.endIndex)
    }

    var body: some View {
        let opening = model.openingAuthority
        let ready = model.phase == .ready
        VStack(spacing: 0) {
            HStack(spacing: Theme.space) {
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(WindowDragGesture())
                    .accessibilityHidden(true)
                // Comes and goes, so it stands first and never moves the buttons after it.
                if model.navigation.permissionIcons(remembered: remembered) > 0 {
                    Button {
                        model.navigation.showingScripts.toggle()
                    } label: {
                        if model.navigation.showsDeviceAccess {
                            HStack(spacing: Theme.compact) {
                                if model.navigation.camera { Label("Camera on", systemImage: "video.fill") }
                                if model.navigation.microphone, !narrow || !model.navigation.camera {
                                    Label("Microphone on", systemImage: "mic.fill")
                                }
                                if model.navigation.locationSite != nil,
                                    !narrow || !(model.navigation.camera || model.navigation.microphone)
                                {
                                    Label("Location allowed", systemImage: "location.fill")
                                }
                            }
                            // Two or more share the row with the extensions button at the standard width.
                            .imageScale(model.navigation.permissionIcons(remembered: remembered) > 1 ? .small : .medium)
                            .foregroundStyle(theme.accent)
                        } else {
                            Label("Site permissions", systemImage: "hand.raised.fill")
                        }
                    }
                    .help("Site permissions")
                }
                Button("Back", systemImage: "arrow.backward") {
                    if model.navigation.canGoBack { model.perform(.back) } else { returnToShelf?() }
                }
                .disabled(!model.navigation.canGoBack && returnToShelf == nil)
                Button("Forward", systemImage: "arrow.forward") { model.perform(.forward) }
                    .disabled(!model.navigation.canGoForward)
                actions()
            }
            .disabled(!ready)
            .frame(height: Theme.header)
            .padding(.trailing, Theme.gap)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            HStack(spacing: Theme.gap) {
                if opening != nil {
                    Image(systemName: "globe")
                        .accessibilityLabel("Opening page…")
                } else if showingSite, model.navigation.siteDetailsSite != nil {
                    Button {
                        model.navigation.showingScripts.toggle()
                    } label: {
                        siteIcon
                    }
                    .accessibilityLabel("Site information")
                    .accessibilityIdentifier("siteInfo")
                    .disabled(!ready)
                    .help("Site information")
                } else if showingSite {
                    Button(action: editAddress) { siteIcon }.accessibilityLabel("Edit address")
                } else {
                    Button("Edit address", systemImage: "magnifyingglass") { editAddress() }
                }
                TextField(
                    "Search or enter address", text: $model.draft, selection: $selection,
                    prompt: showingSite || model.phase == .loading
                        ? Text(verbatim: "") : Text("Search or URL").foregroundStyle(theme.muted)
                )
                .textFieldStyle(.plain)
                .focused($editing)
                .onChange(of: editRequest) { editAddress() }
                .task {
                    guard editOnAppearance else { return }
                    await Task.yield()
                    if !Task.isCancelled { editAddress() }
                }
                .onChange(of: editing) {
                    if editing {
                        if model.draft.isEmpty { editAddress() }
                    } else {
                        if model.draft == originalAddress { model.draft = "" }
                        originalAddress = nil
                        selection = nil
                    }
                    onEdit(editing)
                }
                .accessibilityLabel("Search or enter address")
                .accessibilityIdentifier("address")
                .help(SearchProviders.shared.provider(for: model.draft)?.host ?? "")
                .allowsHitTesting(!showingSite && opening == nil)
                .overlay(alignment: .leading) {
                    if let opening {
                        Text(verbatim: opening)
                            .fontWeight(.semibold)
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .frame(maxWidth: .infinity, minHeight: Theme.site, alignment: .leading)
                            .overlay {
                                // The address can be copied or replaced before the page answers.
                                Button(action: editAddress) { Color.clear.contentShape(Rectangle()) }
                                    .buttonStyle(.plain)
                                    .accessibilityHidden(true)
                            }
                    } else if showingSite, case .web(let address, let secure) = model.navigation.location {
                        SiteSummaryLine(
                            title: model.navigation.decoration.title, authority: address.authority, secure: secure,
                            edit: editAddress)
                    }
                }
                .onSubmit {
                    rejected = !intercept(model.draft) && !model.submit(model.draft)
                    if !rejected {
                        model.draft = ""
                        editing = false
                    }
                }
                .onExitCommand {
                    rejected = false
                    model.draft = ""
                    editing = false
                }
                if editing, model.draft.trimmingCharacters(in: .whitespaces).hasPrefix(":"),
                    let host = SearchProviders.shared.provider(for: model.draft)?.host
                {
                    Text(verbatim: host)
                        .font(.caption.weight(.medium)).lineLimit(1).truncationMode(.head)
                        .foregroundStyle(theme.muted)
                        .help(Text(verbatim: host))
                }
                #if !PLUME_STORE
                    if showingSite, model.navigation.proxyDecision.isFailClosed {
                        Button {
                            if model.navigation.siteDetailsSite != nil {
                                model.navigation.showingScripts.toggle()
                            } else {
                                model.navigation.openProxySettings?()
                            }
                        } label: {
                            Label(
                                proxyBadgeLabel,
                                systemImage: proxyBadgeSymbol
                            )
                            .foregroundStyle(proxyBadgeColor)
                        }
                        .accessibilityIdentifier("proxyStatusBadge")
                        .disabled(!ready)
                        .help(Text(verbatim: proxyBadgeHelp))
                        .transition(.opacity)
                    }
                #endif
                // A narrow card gives its room to the host. Sharing stays in the File menu.
                if sharing, !narrow, showingSite, !model.navigation.isLoading, model.navigation.failure == nil,
                    let link = PageOutput.link(model.navigation.location)
                {
                    ShareLink(item: link) {
                        Label("Share clean link", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("sharePage")
                    .help(Text(verbatim: link.absoluteString))
                }
                LoadControl(model: model).disabled(!ready)
            }
            .padding(.horizontal, Theme.inset)
            .frame(height: Theme.site)
            .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.siteRadius))
            .overlay {
                // The keyboard types here now, which the caret alone doesn’t make clear.
                RoundedRectangle(cornerRadius: Theme.siteRadius)
                    .strokeBorder(theme.accent, lineWidth: Theme.hair)
                    .opacity(editing ? 1 : 0)
                    .animation(still ? nil : .smooth(duration: Theme.fade), value: editing)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .simultaneousGesture(lift, including: showingSite && carry != nil ? .all : .subviews)
            .onChange(of: carrying) {
                guard !carrying else { return }
                carry?(nil, true)
                Task { carried = false }
            }

            if model.phase != .failed && model.navigation.location != .empty && !showingSite {
                SiteIdentity(location: model.navigation.location)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.gap)
            }
            if model.navigation.video.unavailable {
                Text("Play a video on this page first.")
            }
            if rejected && model.phase != .failed && !SearchProviders.shared.lacksEngine(for: model.draft) {
                Text(
                    "Check the address and try again.",
                    comment: "Shown when input cannot safely open or become a search.")
            } else if model.navigation.failed && model.navigation.failure == nil {
                Text(
                    "Couldn’t load the page. Check the address or try again.",
                    comment: "A navigation failed or was blocked.")
            }
        }
        .padding(.horizontal, Theme.inset)
    }
}

#if DEBUG
    #Preview { AddressBar(model: FakePage.preview()) { EmptyView() } }
    #Preview("Website") { AddressBar(model: FakePage.website()) { EmptyView() } }
    #Preview("Long site") { AddressBar(model: FakePage.website(secure: false, long: true)) { EmptyView() } }
    #Preview("Failed") { AddressBar(model: FakePage.website(failed: true)) { EmptyView() } }
    #Preview("Loading") { AddressBar(model: FakePage.website(progress: 0.45)) { EmptyView() } }
#endif
