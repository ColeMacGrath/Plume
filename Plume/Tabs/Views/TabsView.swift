import SwiftUI

/// Tab selection and lifetime commands for one window.
struct TabsView: View {
    /// The tab list owned by the window.
    let model: TabsModel
    @State private var listing = false

    var body: some View {
        VStack(spacing: Theme.gap) {
            HStack(spacing: Theme.space) {
                Button("Tabs", systemImage: "square.on.square") { listing.toggle() }
                    .keyboardShortcut("9")

                Button("New tab", systemImage: "plus") { model.add() }
                    .keyboardShortcut("t")
                    .disabled(model.session.tabs.count >= 1000)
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
                    .keyboardShortcut("p", modifiers: [.option, .command])
                    Button {
                        model.toggleAwake()
                    } label: {
                        if selected.keepAwake {
                            Label("Allow sleep", systemImage: "moon")
                        } else {
                            Label("Keep awake", systemImage: "sun.max")
                        }
                    }
                    Spacer()
                    Button("Close tab", systemImage: "xmark") { model.closeSelected() }
                        .keyboardShortcut("k", modifiers: [.option, .command])
                } else {
                    Spacer()
                    Button("Reopen pinned tab") { model.reopenPin() }
                        .keyboardShortcut("t", modifiers: [.shift, .command])
                }
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .frame(height: Theme.row)
            if listing {
                TabList(model: model, listing: $listing)
                    .onExitCommand { listing = false }
            }
            if model.storageFailed {
                Text("Tabs couldn’t be restored or saved. This window may lose changes when you quit.")
            }
        }
        .padding(.horizontal, Theme.indent)
        .padding(.top, Theme.status)
        .disabled(!model.ready)
    }
}

#if DEBUG
    #Preview("Empty") { TabsView(model: TabsModel.preview()) }
    #Preview("Long address") { TabsView(model: TabsModel.preview(long: true)) }
    #Preview("Storage error") { TabsView(model: TabsModel.preview(failed: true)) }
#endif
