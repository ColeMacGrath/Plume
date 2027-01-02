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
            if let address = stage.browser.tab.address?.url.absoluteString {
                original = address
                model.text = address
            }
            isFocused = true
        }
        .modifier(TypedAhead(stage: stage, model: model))
        .onChange(of: isFocused) {
            guard isFocused, !model.text.isEmpty, model.text == original else { return }
            // Focus puts the cursor at the end, so the selection follows it.
            Task { selection = TextSelection(range: model.text.startIndex..<model.text.endIndex) }
        }
        .task(id: lookup) {
            guard !model.phrase.isEmpty, model.text != original else { return }
            let phrase = model.phrase, space = stage.browser.space.id, results = await commands.matches(phrase)
            guard !Task.isCancelled else { return }
            model.installLocal(results, for: phrase)
            await model.complete(service: commands.service) {
                allowed == true && !stage.browser.space.isPrivate && stage.browser.space.id == space
            }
        }
    }

    /// Everything a lookup depends on.
    ///
    /// The exact text counts, because every edit empties the results.
    private struct Lookup: Equatable {
        let text: String
        let isAllowed: Bool
        let provider: String
        let space: UUID
    }

    private var lookup: Lookup {
        Lookup(
            text: model.text, isAllowed: allowed == true, provider: SearchProviders.shared.choice,
            space: stage.browser.space.id)
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").muted().accessibilityHidden(true)
            TextField("Search or enter address", text: $model.text, selection: $selection)
                .focused($isFocused)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit { if GameWord.matches(model.text) { stage.play() } else { stage.go(to: model.text) } }
                .accessibilityIdentifier("address")
            if !model.text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { model.text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .muted()
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    // The picture keeps its place, and the wider target reaches to the end of the field.
                    .padding(.trailing, -12)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(.fill.tertiary, in: .capsule)
        .padding(10)
        // One line beside the keyboard, so it stops growing like the bar. The results above it grow on.
        .dynamicTypeSize(...BarView.largest)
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

#if DEBUG
    #Preview {
        TouchPreview { SearchCard(stage: $0) }
    }
#endif
