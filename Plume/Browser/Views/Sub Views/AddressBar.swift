import SwiftUI

/// Native navigation controls that keep the displayed site separate from typed input.
struct AddressBar<Actions: View>: View {
    /// The browser receiving the user's commands.
    @Bindable var model: BrowserModel
    /// Whether the window allows sharing a clean link with another app.
    var sharing = true
    /// Whether this site has a saved device choice in the current space.
    var remembered = false
    /// Tells the window to keep the address visible during keyboard input.
    var onEdit: (Bool) -> Void = { _ in }
    /// Whether this field is being created by the address shortcut.
    var editOnAppearance = false
    /// Identifies repeated menu requests while the bar remains on screen.
    var editRequest = 0
    /// Returns to the originating shelf only at the beginning of page history.
    var returnToShelf: (() -> Void)?
    /// Optional extension actions supplied by the window for this space.
    @ViewBuilder let actions: () -> Actions
    @State private var selection: TextSelection?
    @State private var originalAddress: String?
    @State private var rejected = false
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @FocusState private var editing: Bool

    private var showingSite: Bool {
        guard !editing, model.draft.isEmpty, model.phase != .failed else { return false }
        if case .web = model.navigation.location { return true }
        return false
    }

    private var addressSymbol: String {
        if showingSite, case .web(_, let secure) = model.navigation.location {
            return secure ? "lock" : "exclamationmark.triangle"
        }
        return "magnifyingglass"
    }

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

    private func editAddress() {
        rejected = false
        if case .web(let address, _) = model.navigation.location {
            originalAddress = address.url.absoluteString
        } else {
            originalAddress = nil
        }
        model.draft = originalAddress ?? ""
        editing = true
        selection = TextSelection(range: model.draft.startIndex..<model.draft.endIndex)
    }

    var body: some View {
        let opening = model.openingAuthority
        VStack(spacing: 0) {
            HStack(spacing: Theme.space) {
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(WindowDragGesture())
                    .accessibilityHidden(true)
                Button("Back", systemImage: "chevron.backward") {
                    if model.navigation.canGoBack { model.perform(.back) } else { returnToShelf?() }
                }
                .disabled(!model.navigation.canGoBack && returnToShelf == nil)
                Button("Forward", systemImage: "chevron.forward") { model.perform(.forward) }
                    .disabled(!model.navigation.canGoForward)
                actions()
                if model.navigation.scriptSite != nil && !model.navigation.hasCall
                    && (remembered || model.navigation.showsDeviceAccess)
                {
                    Button {
                        model.navigation.showingScripts.toggle()
                    } label: {
                        if model.navigation.showsDeviceAccess {
                            HStack(spacing: Theme.compact) {
                                if model.navigation.camera { Label("Camera on", systemImage: "video.fill") }
                                if model.navigation.microphone { Label("Microphone on", systemImage: "mic.fill") }
                                if model.navigation.locationSite != nil {
                                    Label("Location allowed", systemImage: "location.fill")
                                }
                            }
                            .foregroundStyle(theme.accent)
                        } else {
                            Label("Site permissions", systemImage: "hand.raised.fill")
                        }
                    }
                    .help("Site permissions")
                }
            }
            .frame(height: Theme.header)
            .padding(.trailing, Theme.gap)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            HStack(spacing: Theme.gap) {
                if opening != nil {
                    Image(systemName: "globe")
                        .accessibilityLabel("Opening page…")
                } else if showingSite, model.navigation.siteDetailsSite != nil {
                    Button("Site information", systemImage: addressSymbol) {
                        model.navigation.showingScripts.toggle()
                    }
                    .accessibilityIdentifier("siteInfo")
                    .help("Site information")
                } else {
                    Button("Edit address", systemImage: addressSymbol) { editAddress() }
                }
                TextField(
                    "Search or enter address", text: $model.draft, selection: $selection,
                    prompt: showingSite || model.phase == .loading
                        ? Text(verbatim: "") : Text("Search or enter address").foregroundStyle(theme.muted)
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
                .allowsHitTesting(!showingSite)
                .overlay(alignment: .leading) {
                    if let opening {
                        Text(verbatim: opening)
                            .fontWeight(.semibold)
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                            .truncationMode(.head)
                    } else if showingSite, case .web(let address, let secure) = model.navigation.location {
                        HStack(spacing: Theme.compact) {
                            if !secure { Text("Not secure").fontWidth(.condensed).fixedSize() }
                            Text(verbatim: address.authority)
                                .fontWeight(.semibold)
                                .fontWidth(secure ? .standard : .condensed)
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                        .frame(maxWidth: .infinity, minHeight: Theme.address, alignment: .leading)
                        .accessibilityElement(children: .contain)
                        .overlay {
                            // The button owns the first mouse-up. Keep the host and warning readable to VoiceOver.
                            Button(action: editAddress) {
                                Color.clear.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHidden(true)
                        }
                    }
                }
                .onSubmit {
                    rejected = !model.submit(model.draft)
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
                    .help(Text(verbatim: proxyBadgeHelp))
                    .transition(.opacity)
                }
                if sharing, showingSite, !model.navigation.isLoading, model.navigation.failure == nil,
                    let link = PageOutput.link(model.navigation.location)
                {
                    ShareLink(item: link) {
                        Label("Share clean link", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("sharePage")
                    .help(Text(verbatim: link.absoluteString))
                }
                LoadControl(model: model)
            }
            .padding(.horizontal, Theme.inset)
            .frame(height: Theme.address)
            .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.inset))
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)

            if model.phase != .failed && model.navigation.location != .empty && !showingSite {
                SiteIdentity(location: model.navigation.location)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.gap)
            }
            if model.navigation.video.unavailable {
                Text("Play a video on this page first.")
            }
            if rejected && model.phase != .failed {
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
