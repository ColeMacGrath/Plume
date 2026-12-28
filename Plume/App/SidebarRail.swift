import SwiftUI

/// The sidebar with icons only: the same places in the same order as the full one, without their names.
struct SidebarRail<Transfers: View>: View {
    /// The window’s tabs.
    let tabs: TabsModel
    /// The visible website, also while it opens, or nil for the start page, local content and a failed page.
    let browser: BrowserModel?
    /// Whether the window is temporary.
    let isPrivate: Bool
    /// Whether this site has a saved device choice in the current space.
    let remembered: Bool
    /// Whether the full sidebar has a message that an icon can’t carry.
    let attention: Bool
    /// Whether an update waits, and whether it fixes a security problem.
    ///
    /// Always nil in the App Store version.
    var criticalUpdate: Bool? = nil
    /// Returns to the shelf at the beginning of page history.
    let back: (() -> Void)?
    /// The ordinary spaces in display order.
    let spaces: [SpaceListing]
    /// The visible space.
    let selectedSpace: UUID
    /// The visible space’s name.
    let spaceName: String
    /// Switches the space, or nil while that isn’t possible.
    let chooseSpace: ((UUID) -> Void)?
    /// Opens the space manager.
    let manageSpaces: () -> Void
    /// Hides the sidebar.
    let hide: () -> Void
    /// Opens the full panel with the address ready for typing.
    let edit: () -> Void
    /// Opens the full panel over the page.
    let peek: () -> Void
    /// Opens the command bar.
    let newTab: () -> Void
    /// The download summary for this space, empty without transfers.
    @ViewBuilder let transfers: () -> Transfers
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var symbol: String {
        if browser?.openingAddress != nil { return "globe" }
        if tabs.localPage != nil { return "doc.richtext" }
        if tabs.addonPage { return "puzzlepiece.extension" }
        return "magnifyingglass"
    }

    var body: some View {
        let page = browser?.navigation
        let ready = browser?.phase == .ready
        VStack(spacing: 0) {
            Rectangle().fill(.clear).contentShape(Rectangle()).gesture(WindowDragGesture())
                .frame(height: Theme.header)
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                Button("Back", systemImage: "arrow.backward") {
                    if ready, page?.canGoBack == true { browser?.perform(.back) } else { back?() }
                }
                .disabled((!ready || page?.canGoBack != true) && back == nil)
                .help("Back")
                Button("Forward", systemImage: "arrow.forward") { browser?.perform(.forward) }
                    .disabled(!ready || page?.canGoForward != true)
                    .help("Forward")
            }
            SiteTile(
                page: page, symbol: symbol, remembered: remembered,
                open: {
                    if browser == nil, !tabs.usesStartPage || symbol != "magnifyingglass" { peek() } else { edit() }
                },
                details: { page?.showingScripts.toggle() }
            )
            .padding(.top, Theme.status)
            .padding(.bottom, Theme.space)
            TabList(model: tabs, leave: { tabs.current?.takeInput() }, rail: true)
                .buttonStyle(.plain)
            VStack(spacing: Theme.compact) {
                if attention {
                    Button("Show message", systemImage: "exclamationmark.triangle.fill", action: peek)
                        .foregroundStyle(theme.hangUp)
                        .help("Show message")
                        .accessibilityIdentifier("railMessage")
                }
                #if !PLUME_STORE
                    if let criticalUpdate { UpdateSign(critical: criticalUpdate).transition(.opacity) }
                #endif
                HStack(spacing: 0) {
                    Button("Hide Sidebar", systemImage: "sidebar.left", action: hide).help("Hide Sidebar")
                    Button("New tab", systemImage: "plus", action: newTab)
                        .disabled(tabs.session.tabs.count >= 1000)
                        .help("New tab")
                }
                // Downloads joins the space only while there are transfers, so the initial is usually alone.
                HStack(spacing: Theme.compact) {
                    if isPrivate {
                        Image(systemName: "theatermasks.fill")
                            .frame(width: Theme.initial, height: Theme.initial)
                            .accessibilityLabel("Private")
                            .help("Private")
                    } else {
                        SpaceInitial(
                            spaces: spaces, selected: selectedSpace, name: spaceName, choose: chooseSpace,
                            manage: manageSpaces)
                    }
                    transfers()
                }
                .frame(height: Theme.row)
            }
            .padding(.vertical, Theme.gap)
            .animation(reduceMotion ? nil : .smooth(duration: Theme.slide), value: criticalUpdate == nil)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(QuietButtonStyle())
        .foregroundStyle(theme.ink)
        .disabled(!tabs.ready)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
    }
}

#if DEBUG
    #Preview {
        SidebarRail(
            tabs: TabsModel.preview(), browser: FakePage.website(), isPrivate: false, remembered: false,
            attention: false, back: nil, spaces: [], selectedSpace: UUID(),
            spaceName: "Personal", chooseSpace: nil,
            manageSpaces: {}, hide: {}, edit: {}, peek: {}, newTab: {}
        ) { EmptyView() }
        .frame(width: Theme.rail)
    }
#endif
