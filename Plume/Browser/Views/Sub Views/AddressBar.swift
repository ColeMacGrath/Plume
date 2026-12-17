import SwiftUI

/// Native navigation controls that keep the displayed site separate from typed input.
struct AddressBar: View {
    /// The browser receiving the user's commands.
    @Bindable var model: BrowserModel
    @State private var selection: TextSelection?
    @State private var rejected = false
    @Environment(\.plumeTheme) private var theme
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.space) {
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(WindowDragGesture())
                    .accessibilityHidden(true)
                Button("Back", systemImage: "chevron.backward") { model.perform(.back) }
                    .disabled(!model.navigation.canGoBack)
                    .keyboardShortcut(.leftArrow, modifiers: [.option, .command])
                Button("Forward", systemImage: "chevron.forward") { model.perform(.forward) }
                    .disabled(!model.navigation.canGoForward)
                    .keyboardShortcut(.rightArrow, modifiers: [.option, .command])
                LoadControl(model: model)
                if model.navigation.scriptSite != nil {
                    Button("Website JavaScript", systemImage: "slider.horizontal.3") {
                        model.navigation.showingScripts.toggle()
                    }
                    .keyboardShortcut("j", modifiers: [.option, .command])
                    .help("Website JavaScript")
                }
                if case .web = model.navigation.location {
                    Button("Full-screen video", systemImage: "arrow.up.left.and.arrow.down.right") {
                        model.navigation.video.begin()
                    }
                    .disabled(model.navigation.isLoading || model.navigation.failure != nil)
                    .help("Full-screen video")
                }
            }
            .frame(height: Theme.header)
            .padding(.trailing, Theme.gap)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            HStack(spacing: Theme.gap) {
                Button("Edit address", systemImage: "magnifyingglass") {
                    rejected = false
                    if case .web(let address, _) = model.navigation.location {
                        model.draft = address.url.absoluteString
                    } else {
                        model.draft = ""
                    }
                    editing = true
                    selection = TextSelection(range: model.draft.startIndex..<model.draft.endIndex)
                }
                .keyboardShortcut("l")
                TextField(
                    "Search Google or enter an address", text: $model.draft, selection: $selection,
                    prompt: Text("Search or enter address").foregroundStyle(theme.muted)
                )
                .textFieldStyle(.plain)
                .focused($editing)
                .accessibilityLabel("Search Google or enter an address")
                .accessibilityIdentifier("address")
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
            }
            .padding(.horizontal, Theme.inset)
            .frame(height: Theme.address)
            .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.inset))
            .overlay(alignment: .bottom) { LoadProgress(status: model.navigation) }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)

            if model.phase != .failed {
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
    #Preview { AddressBar(model: FakePage.preview()) }
    #Preview("Website") { AddressBar(model: FakePage.website()) }
    #Preview("Long site") { AddressBar(model: FakePage.website(secure: false, long: true)) }
    #Preview("Failed") { AddressBar(model: FakePage.website(failed: true)) }
    #Preview("Loading") { AddressBar(model: FakePage.website(progress: 0.45)) }
#endif
