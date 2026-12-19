import SwiftUI

/// Native in-page search controls that reserve their own row outside the web view.
struct FindBar: View {
    /// Transient search direction, phrase and answer.
    @Bindable var finder: FindModel
    /// The mounted document handling match requests.
    let page: PageNavigation
    @FocusState private var focused: Bool
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        HStack(spacing: Theme.gap) {
            HStack(spacing: Theme.gap) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                SearchField(
                    draft: $finder.text, send: { finder.move(backwards: false) }, down: { false },
                    cancel: { finder.dismiss(on: page) }, identifier: "findOnPage",
                    prompt: String(localized: "Find on page")
                )
                .focused($focused)
                if finder.tooLong {
                    Text("Too long").fixedSize()
                } else if finder.matched == false {
                    Text("No match").fixedSize()
                } else if finder.matched == true {
                    Image(systemName: "checkmark.circle").accessibilityLabel("Match found")
                }
            }
            .padding(.horizontal, Theme.space)
            .frame(height: Theme.address)
            .background(theme.field, in: Capsule())
            Group {
                Button("Previous match", systemImage: "chevron.up") { finder.move(backwards: true) }
                Button("Next match", systemImage: "chevron.down") { finder.move(backwards: false) }
            }
            .disabled(finder.text.isEmpty || finder.tooLong)
            Button("Close Find", systemImage: "xmark") { finder.dismiss(on: page) }
                .keyboardShortcut(.cancelAction)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.glass)
        .padding(.horizontal, Theme.space)
        .padding(.vertical, Theme.status)
        .foregroundStyle(theme.ink)
        .background(theme.surface)
        .defaultFocus($focused, true)
        .task(id: finder.focus) {
            await Task.yield()
            if !Task.isCancelled && finder.visible { focused = true }
        }
        .task(id: finder.revision) { await finder.submit(on: page) }
        .onDisappear { finder.dismiss(on: page) }
    }
}

#if DEBUG
    #Preview {
        FindBar(finder: FindModel(), page: PageNavigation())
    }
    #Preview("Long") {
        let model = FindModel()
        let _ = { model.text = String(repeating: "Field ", count: 400) }()
        FindBar(finder: model, page: PageNavigation())
    }
#endif
