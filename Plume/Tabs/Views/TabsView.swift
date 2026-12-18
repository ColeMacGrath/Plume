import SwiftUI

/// The space header, flat tab list and commands for one window.
struct TabsView<Transfers: View>: View {
    /// The tabs belonging to this window.
    let model: TabsModel
    /// Tells the window when keyboard selection needs the sidebar.
    var onBrowse: (Bool) -> Void = { _ in }
    /// Whether the keyboard opened this list for selection.
    var browseOnAppearance = false
    /// The download summary provided by the app for this space.
    @ViewBuilder let transfers: () -> Transfers
    @FocusState private var browsing: Bool
    @FocusState private var summaryFocused: Bool
    @State private var showingDownloads = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(spacing: Theme.gap) {
            HStack(spacing: Theme.gap) {
                Button {
                    browsing.toggle()
                } label: {
                    HStack(spacing: Theme.gap) {
                        Text("Personal").font(Theme.heading)
                        Image(systemName: "chevron.right").foregroundStyle(theme.muted)
                    }
                }
                .keyboardShortcut("9")
                .help("Focus tabs")
                Spacer()
                if let selected = model.selected {
                    Button {
                        model.togglePin()
                    } label: {
                        if selected.pinned {
                            Label("Unpin tab", systemImage: "pin.slash")
                        } else {
                            Label("Pin tab", systemImage: "pin")
                        }
                    }
                    .help(selected.pinned ? Text("Unpin tab") : Text("Pin tab"))
                    .labelStyle(.iconOnly)
                    .keyboardShortcut("p", modifiers: [.option, .command])
                    Button("Close tab", systemImage: "xmark") { model.closeSelected() }
                        .labelStyle(.iconOnly)
                        .keyboardShortcut("k", modifiers: [.option, .command])
                        .help("Close tab")
                    Button {
                        model.toggleAwake()
                    } label: {
                        if selected.keepAwake {
                            Label("Allow sleep", systemImage: "sun.max.fill")
                        } else {
                            Label("Keep awake", systemImage: "moon")
                        }
                    }.labelStyle(.iconOnly)
                        .help(selected.keepAwake ? Text("Allow sleep") : Text("Keep awake"))
                }
            }
            .padding(.horizontal, Theme.gap)
            .padding(.top, Theme.space)
            TabList(model: model)
                .focusable()
                .focused($browsing)
                .task {
                    guard browseOnAppearance else { return }
                    await Task.yield()
                    if !Task.isCancelled { browsing = true }
                }
                .onChange(of: browsing) { onBrowse(browsing) }
                .onMoveCommand { direction in
                    if direction == .down { model.advance(by: 1) }
                    if direction == .up { model.advance(by: -1) }
                }
                .onExitCommand { browsing = false }
            if model.selected == nil && model.ready {
                Button("Reopen pinned tab") { model.reopenPin() }
                    .keyboardShortcut("t", modifiers: [.shift, .command])
            }
            if model.storageFailed {
                Text("Tabs couldn’t be restored or saved. This window may lose changes when you quit.")
            }
            if showingDownloads {
                transfers()
                    .focusable()
                    .focused($summaryFocused)
                    .onAppear { summaryFocused = true }
                    .onExitCommand { showingDownloads = false }
                    .transition(.opacity)
            }
            HStack(spacing: Theme.indent) {
                Button {
                    model.add()
                } label: {
                    HStack(spacing: Theme.gap) {
                        Label("New tab", systemImage: "plus")
                        Spacer(minLength: 0)
                        Text(verbatim: "⌘T").foregroundStyle(theme.muted).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .keyboardShortcut("t")
                .disabled(model.session.tabs.count >= 1000)
                Button("Split view", systemImage: "rectangle.split.2x1") {}
                    .disabled(true)
                    .labelStyle(.iconOnly)
                    .help("Split view is not available yet.")
                Button("Downloads", systemImage: "arrow.down.to.line") {
                    showingDownloads.toggle()
                }
                .labelStyle(.iconOnly)
                .accessibilityAddTraits(showingDownloads ? .isSelected : [])
            }
            .padding(.horizontal, Theme.gap)
            .frame(height: Theme.row)
        }
        .animation(still ? nil : .easeOut(duration: Theme.fade), value: showingDownloads)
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
