import SwiftUI

/// The space header, flat tab list and commands for one window.
struct TabsView<Transfers: View>: View {
    /// The tabs belonging to this window.
    let model: TabsModel
    /// Whether to label the sidebar as temporary.
    var privateWindow = false
    /// The current ordinary space shown in the sidebar.
    var spaceName = String(localized: "Personal")
    /// Opens the Spaces page in Settings, or nil in a private window.
    var manageSpaces: (() -> Void)?
    /// Reports tab list focus, including focus from a click on empty space.
    var onBrowse: (Bool) -> Void = { _ in }
    /// Keeps the sidebar available while its space chooser is open.
    var onChooseSpace: (Bool) -> Void = { _ in }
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
    /// The download summary provided by the app for this space.
    @ViewBuilder let transfers: () -> Transfers
    @FocusState private var browsing: Bool
    @State private var choosing = false
    @State private var hovering = false
    /// Whether a click gave the list the keyboard, which needs no ring until an arrow key is used.
    @State private var pointed = false
    @Environment(\.plumeTheme) private var theme

    private var title: some View {
        HStack(spacing: Theme.gap) {
            if privateWindow {
                Image(systemName: "theatermasks.fill")
                    .font(Theme.body)
                    .accessibilityHidden(true)
            }
            Text(verbatim: privateWindow ? String(localized: "Private") : spaceName)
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
                Text("New tab").fixedSize()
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
                        .frame(height: Theme.outer)
                        .background(
                            hovering || choosing ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: Theme.gap)
                        )
                        .contentShape(Rectangle())
                    }
                    .onHover { hovering = $0 }
                    .padding(.leading, -Theme.status)
                    .popover(isPresented: $choosing, arrowEdge: .trailing) {
                        SpaceChooser(
                            spaces: spaces, selected: selectedSpace, choose: chooseSpace, manage: manageSpaces)
                    }
                    .onChange(of: choosing) { onChooseSpace(choosing) }
                    .onDisappear { if choosing { onChooseSpace(false) } }
                    .accessibilityLabel("Spaces")
                    .accessibilityValue(Text(verbatim: spaceName))
                    .accessibilityIdentifier("spaceMenu")
                    .help("Spaces")
                } else {
                    title.foregroundStyle(theme.muted).frame(height: Theme.outer)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, Theme.compact)
            .padding(.top, Theme.space)
            TabList(model: model, leave: leaveList)
                .focusable()
                .focusEffectDisabled(pointed)
                .focused($browsing)
                .onChange(of: browseRequest) { browsing = true }
                .task {
                    guard browseOnAppearance else { return }
                    await Task.yield()
                    if !Task.isCancelled { browsing = true }
                }
                .onChange(of: browsing) {
                    // Moving focus while the button is down would cancel the click, so only hide the ring.
                    pointed = browsing && NSApplication.shared.currentEvent?.type == .leftMouseDown
                    onBrowse(browsing)
                    if !browsing { model.current?.takeInput() }
                }
                .onMoveCommand { direction in
                    pointed = false
                    if direction == .down { model.advance(by: 1) }
                    if direction == .up { model.advance(by: -1) }
                }
                .onExitCommand { browsing = false }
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
                        SpaceDots(spaces: spaces, selected: selectedSpace, choose: chooseSpace, step: Theme.margin)
                    }
                }
                VStack(spacing: 0) {
                    HStack(spacing: Theme.compact) { footer }
                    if dots, let selectedSpace {
                        SpaceDots(spaces: spaces, selected: selectedSpace, choose: chooseSpace)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.inset)
        .padding(.bottom, Theme.inset)
        .disabled(!model.ready)
    }
}

#if DEBUG
    #Preview("Empty") { TabsView(model: TabsModel.preview()) { EmptyView() } }
    #Preview("Long address") { TabsView(model: TabsModel.preview(long: true)) { EmptyView() } }
    #Preview("Storage error") { TabsView(model: TabsModel.preview(failed: true)) { EmptyView() } }
#endif
