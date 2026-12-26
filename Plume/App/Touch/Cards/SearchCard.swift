import SwiftUI

/// Finds a tab, a saved page or a website while someone types.
struct SearchCard: View {
    /// The window.
    let stage: Stage
    @State private var model = CommandBarModel()
    @State private var selection: TextSelection?
    /// The address on screen, until someone changes it.
    @State private var original = ""
    @AppStorage("googlePhraseSuggestions") private var allowed: Bool?
    @FocusState private var isFocused: Bool

    /// The question about suggestions appears the first time it would matter.
    private var asks: Bool {
        allowed == nil && !stage.browser.space.isPrivate && SearchProviders.shared.choice == "g"
            && GoogleSuggestions.request(model.phrase) != nil
    }

    private var rows: [CommandMatch] {
        model.phrase.isEmpty || model.text == original ? [] : Array(model.rows.prefix(6))
    }

    var body: some View {
        // The field stays next to the keyboard, or on top like the command bar on the Mac.
        let order = stage.isMac ? AnyLayout(FieldFirst()) : AnyLayout(VStackLayout(spacing: 0))
        order {
            ScrollView {
                VStack(spacing: 0) {
                    if asks { SuggestionChoice(allowed: $allowed).padding(.bottom, 8) }
                    ForEach(rows) { SearchRow(match: $0, stage: stage) { choose($0) } }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, stage.isMac ? 10 : 6)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                    let next = asks || !rows.isEmpty ? height : 0
                    guard abs(next - stage.searchHeight) > 0.5 else { return }
                    stage.animate(Feel.drop) { stage.searchHeight = next }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.bottom)
            field
        }
        .onAppear {
            // The address waits selected, so typing replaces it and a tap edits it.
            if let address = stage.browser.tab.record?.address?.url.absoluteString {
                original = address
                model.text = address
            }
            isFocused = true
        }
        .onChange(of: isFocused) {
            guard isFocused, !model.text.isEmpty, model.text == original else { return }
            // Focus puts the cursor at the end, so the selection follows it.
            Task { selection = TextSelection(range: model.text.startIndex..<model.text.endIndex) }
        }
        .task(id: model.phrase) {
            guard !model.phrase.isEmpty, model.text != original else { return }
            let phrase = model.phrase, results = await commands.matches(phrase)
            guard !Task.isCancelled else { return }
            model.installLocal(results, for: phrase)
            await model.complete(enabled: allowed == true && !stage.browser.space.isPrivate, service: commands.service)
        }
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search or enter address", text: $model.text, selection: $selection)
                .focused($isFocused)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit { stage.go(to: model.text) }
                .accessibilityIdentifier("address")
            if !model.text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { model.text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 44)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(.fill.tertiary, in: .capsule)
        .padding(10)
    }

    private var commands: WindowCommands {
        let browser = stage.browser, library = browser.space.isPrivate ? nil : LibraryAccess.ordinary(browser.sessions)
        return WindowCommands(
            tabs: browser.tabs, library: library?.store, space: library?.space, proxy: browser.sessions.proxy)
    }

    private func choose(_ match: CommandMatch) {
        switch match.action {
        case .blank:
            stage.closeCard()
            stage.newTab(from: stage.frame(.main).center)
        case .tab(let id), .inside(let id, _, _):
            let point = stage.frame(.main).center
            stage.closeCard()
            stage.show(stage.browser.handle(id), from: point)
        case .visit(let address): stage.go(to: address)
        }
    }
}
