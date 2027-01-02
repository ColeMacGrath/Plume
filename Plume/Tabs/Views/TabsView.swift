import SwiftUI

/// The space header, flat tab list and commands for one window.
struct TabsView<Host: TabHost, Transfers: View>: View {
    /// The window and its tabs.
    let host: Host
    /// Whether to label the sidebar as temporary.
    var privateWindow = false
    /// The current ordinary space shown in the sidebar.
    var spaceName = String(localized: "Personal")
    /// Opens the Spaces page in Settings, or nil in a private window.
    var manageSpaces: (() -> Void)?
    /// Shows private browsing where it is one of the spaces of a window.
    var showPrivate: (() -> Void)?
    /// Reports tab list focus, including focus from a click on empty space.
    var onBrowse: (Bool) -> Void = { _ in }
    /// Keeps the sidebar available while its space chooser is open.
    var onChooseSpace: (Bool) -> Void = { _ in }
    /// Whether the list can have the keyboard now.
    var canBrowse = true
    /// Whether the keyboard opened this list for selection.
    var browseOnAppearance = false
    /// Identifies a fresh menu request while the list is already visible.
    var browseRequest = 0
    /// Presents the new-tab command bar in a normal browsing window.
    var newTab: (() -> Void)?
    /// Reveals the native destination without closing any open tabs.
    var showStartPage: (() -> Void)?
    /// The window's ordinary profiles in display order.
    var spaces: [SpaceListing] = []
    /// The currently visible profile.
    var selectedSpace: UUID?
    /// Requests the same profile switch as the sidebar swipe.
    var chooseSpace: ((UUID) -> Void)?
    /// The last controls below the tabs, such as the download summary of this space.
    @ViewBuilder let transfers: () -> Transfers
    @FocusState private var browsing: Bool
    @State private var choosing = false
    @State private var hovering = false
    /// Whether a click gave the list the keyboard, which needs no ring until an arrow key is used.
    @State private var pointed = false
    @Environment(\.plumeTheme) private var theme

    private var model: TabsModel { host.tabs }

    private var shownName: String { privateWindow ? String(localized: "Private") : spaceName }

    // On iPad the menu needs room to stay inside the window when the sidebar touches its edge.
    private var chooserEdge: Edge? {
        #if os(macOS)
            .trailing
        #else
            nil
        #endif
    }

    /// Whether the pointer is giving the list the keyboard.
    private var clicked: Bool {
        #if os(macOS)
            NSApplication.shared.currentEvent?.type == .leftMouseDown
        #else
            false
        #endif
    }

    private var title: some View {
        HStack(spacing: Theme.gap) {
            if privateWindow {
                Image(systemName: "theatermasks.fill")
                    .font(Theme.body)
                    .accessibilityHidden(true)
            } else if let icon = spaces.first(where: { $0.id == selectedSpace })?.icon {
                SpaceBadge(icon: icon).font(Theme.body)
            }
            Text(verbatim: shownName)
                .font(Theme.spaceName)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private func leaveList() {
        browsing = false
        model.current?.takeInput()
    }

    @ViewBuilder private var footer: some View {
        Button {
            if let newTab { newTab() } else { model.add() }
        } label: {
            HStack(spacing: Theme.tabRadius) {
                Image(systemName: "plus").frame(width: Theme.icon)
                Text("New tab")
                    #if os(macOS)
                        .fixedSize()
                    #else
                        // Large text shares this line with two buttons.
                        .lineLimit(2).minimumScaleFactor(0.6)
                    #endif
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.inset)
        }
        .buttonStyle(QuietRowStyle())
        .disabled(model.session.tabs.count >= 1000)
        if model.usesStartPage {
            Button("Show Start Page", systemImage: "house") { showStartPage?() }
                .labelStyle(.iconOnly)
                .buttonStyle(QuietButtonStyle())
                .help("Show Start Page")
                .disabled(showStartPage == nil)
        }
        transfers()
    }

    var body: some View {
        VStack(spacing: Theme.gap) {
            HStack(spacing: Theme.hair) {
                if let manageSpaces {
                    Button {
                        choosing.toggle()
                    } label: {
                        HStack(spacing: Theme.compact) {
                            title
                            Image(systemName: "chevron.down").imageScale(.small)
                        }
                        .foregroundStyle(theme.muted)
                        .padding(.horizontal, Theme.status)
                        .frame(minHeight: Theme.spaceRow)
                        .background(
                            hovering || choosing ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: Theme.gap)
                        )
                        .contentShape(Rectangle())
                    }
                    .onHover { hovering = $0 }
                    .padding(.leading, -Theme.status)
                    .popover(isPresented: $choosing, arrowEdge: chooserEdge) {
                        SpaceChooser(
                            spaces: spaces, selected: privateWindow ? nil : selectedSpace, choose: chooseSpace,
                            showPrivate: showPrivate, manage: manageSpaces)
                    }
                    .onChange(of: choosing) { onChooseSpace(choosing) }
                    .onDisappear { if choosing { onChooseSpace(false) } }
                    .accessibilityLabel("Spaces")
                    .accessibilityValue(Text(verbatim: shownName))
                    .accessibilityIdentifier("spaceMenu")
                    .help("Spaces")
                } else {
                    title.foregroundStyle(theme.muted).frame(minHeight: Theme.spaceRow)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, Theme.compact)
            .padding(.top, Theme.space)
            TabList(host: host, leave: leaveList)
                .focusable(canBrowse)
                .focusEffectDisabled(pointed)
                .focused($browsing)
                .onChange(of: browseRequest) {
                    pointed = false
                    browsing = true
                }
                .task {
                    guard browseOnAppearance else { return }
                    await Task.yield()
                    if !Task.isCancelled { browsing = true }
                }
                .onChange(of: browsing) {
                    // Moving focus while the button is down would cancel the click, so only hide the ring.
                    pointed = browsing && clicked
                    onBrowse(browsing)
                    if !browsing { model.current?.takeInput() }
                }
                .onKeyPress(keys: [.upArrow, .downArrow, .escape]) { press in
                    guard press.modifiers.isDisjoint(with: [.command, .control, .option, .shift]) else {
                        return .ignored
                    }
                    pointed = false
                    switch press.key {
                    case .downArrow: model.advance(by: 1)
                    case .upArrow: model.advance(by: -1)
                    default: browsing = false
                    }
                    return .handled
                }
            if model.selected == nil && model.ready {
                Button("Reopen pinned tab") { model.reopenPin() }
            }
            if model.storageFailed {
                Text("Tabs couldn’t be restored or saved. This window may lose changes when you quit.")
            }
            let dots = !privateWindow && spaces.count > 1
            // The spaces share the last line while there is room, and otherwise get their own.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.compact) {
                    footer
                    if dots, let selectedSpace {
                        SpaceDots(spaces: spaces, selected: selectedSpace, choose: chooseSpace, step: Theme.spaceStep)
                    }
                }
                VStack(spacing: 0) {
                    HStack(spacing: Theme.compact) { footer }
                    if dots, let selectedSpace {
                        SpaceDots(spaces: spaces, selected: selectedSpace, choose: chooseSpace)
                    }
                }
            }
            // The buttons stop growing at the largest ordinary text size, like the system's own bars.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.inset)
        .padding(.bottom, Theme.inset)
        .disabled(!model.ready)
    }
}

#if DEBUG && os(macOS)
    #Preview("Empty") { TabsView(host: TabsModel.preview()) { EmptyView() } }
    #Preview("Long address") { TabsView(host: TabsModel.preview(long: true)) { EmptyView() } }
    #Preview("Storage error") { TabsView(host: TabsModel.preview(failed: true)) { EmptyView() } }
#endif
