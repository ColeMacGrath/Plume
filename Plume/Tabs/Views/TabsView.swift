import SwiftUI

/// The space header, flat tab list and commands for one window.
struct TabsView<Transfers: View>: View {
    /// The tabs belonging to this window.
    let model: TabsModel
    /// Whether to label the sidebar as temporary.
    var privateWindow = false
    /// The current ordinary space shown in the sidebar.
    var spaceName = String(localized: "Personal")
    /// The ordinary window's space chooser.
    var manageSpaces: (() -> Void)?
    /// Tells the window when keyboard selection needs the sidebar.
    var onBrowse: (Bool) -> Void = { _ in }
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
    /// Whether a click gave the list the keyboard, which needs no ring until an arrow key is used.
    @State private var pointed = false
    @Environment(\.plumeTheme) private var theme

    private func leaveList() {
        browsing = false
        model.current?.takeInput()
    }

    var body: some View {
        VStack(spacing: Theme.gap) {
            HStack(spacing: Theme.gap) {
                Button {
                    browsing.toggle()
                } label: {
                    HStack(spacing: Theme.gap) {
                        if privateWindow {
                            Image(systemName: "theatermasks.fill")
                                .font(Theme.body)
                                .accessibilityHidden(true)
                        }
                        Text(verbatim: privateWindow ? String(localized: "Private") : spaceName)
                            .font(privateWindow ? Theme.title.bold() : Theme.heading)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                            .truncationMode(.tail)
                        if manageSpaces == nil { Image(systemName: "chevron.right").foregroundStyle(theme.muted) }
                    }
                }
                .help("Focus tabs")
                if let manageSpaces {
                    Button("Manage spaces", systemImage: "chevron.down", action: manageSpaces)
                        .labelStyle(.iconOnly).foregroundStyle(theme.muted).help("Manage spaces")
                }
                Spacer(minLength: 0)
                if model.selected != nil {
                    Button("Close tab", systemImage: "xmark") { model.closeSelected() }
                        .labelStyle(.iconOnly)
                        .help("Close tab")
                }
            }
            .padding(.horizontal, Theme.gap)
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
            HStack(spacing: Theme.indent) {
                Button {
                    if let newTab { newTab() } else { model.add() }
                } label: {
                    Label("New tab", systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .disabled(model.session.tabs.count >= 1000)
                if model.usesStartPage {
                    Button("Show Start Page", systemImage: "house") { showStartPage?() }
                        .labelStyle(.iconOnly)
                        .help("Show Start Page")
                        .disabled(showStartPage == nil)
                }
                transfers()
            }
            .padding(.horizontal, Theme.gap)
            .frame(height: Theme.row)
            if !privateWindow, spaces.count > 1, let selectedSpace {
                SpaceDots(spaces: spaces, selected: selectedSpace, choose: chooseSpace)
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
