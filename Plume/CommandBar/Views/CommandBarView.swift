import SwiftUI

/// A window-local command field that stays anchored as the results resize beneath it.
struct CommandBarView: View {
    /// The optional ordinary search service.
    let service: (any SearchSuggestions)?
    /// Looks up local destinations within the current window and space.
    let lookup: (String) async -> [CommandMatch]
    /// Matches live documents without sharing the query with a search provider.
    let inside: (String) async -> [CommandMatch]
    /// Applies a checked action.
    let choose: (CommandMatch.Action) -> Void
    /// Dismisses the command field without creating a tab.
    let dismiss: () -> Void
    /// Whether a visible document behind the field is still loading.
    let pageLoading: Bool
    /// Takes words that mean something to Plume itself, before the text becomes an address or a search.
    var intercept: (String) -> Bool = { _ in false }
    @State private var model = CommandBarModel()
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid
    #if PLUME_STORE
        #if DEBUG
            @State private var allowed: Bool?
        #else
            @AppStorage("googlePhraseSuggestions") private var allowed: Bool?
        #endif
        private var enabled: Bool { allowed == true }
    #elseif DEBUG
        @State private var enabled = true
    #else
        @AppStorage("googlePhraseSuggestions") private var enabled = true
    #endif

    private func submit() {
        if let item = model.rows.first(where: { $0.id == model.selected }) {
            choose(item.action)
        } else if !model.pageText, intercept(model.phrase) {
            dismiss()
        } else if !model.pageText, let address = SearchProviders.shared.submitted(model.phrase) {
            choose(.visit(address))
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let rows = model.rows
            let opaque = solid || theme.increased
            let shape = RoundedRectangle(cornerRadius: Theme.cardRadius)
            let top = min(Theme.commandInset, max(Theme.header, proxy.size.height - Theme.commandHeight))
            ZStack(alignment: .top) {
                theme.shade.contentShape(Rectangle()).onTapGesture { dismiss() }.accessibilityHidden(true)
                VStack(spacing: 0) {
                    HStack(spacing: Theme.space) {
                        Image(systemName: "magnifyingglass").accessibilityHidden(true)
                        SearchField(
                            draft: $model.text, send: submit, down: { model.move(1) },
                            cancel: dismiss, up: { model.move(-1) }, focusOnInsertion: true,
                            pageLoading: pageLoading, identifier: "commandSearch",
                            prompt: model.pageText
                                ? String(localized: "Find text in loaded tabs")
                                : String(localized: "Search or enter address")
                        )
                        .id(model.pageText)
                        Button {
                            model.toggleScope()
                        } label: {
                            if model.pageText {
                                Label("Web", systemImage: "globe")
                            } else {
                                Label("Page text", systemImage: "doc.text.magnifyingglass")
                            }
                        }
                        .buttonStyle(.glass)
                        .font(.callout)
                        .accessibilityIdentifier("textScope")
                        Button("Close", systemImage: "xmark.circle.fill", action: dismiss)
                            .keyboardShortcut(.cancelAction)
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(theme.muted)
                    }
                    .font(Theme.title)
                    .padding(.horizontal, Theme.group)
                    .frame(height: Theme.search)
                    Divider().padding(.horizontal, Theme.inset)
                    if rows.isEmpty && model.pageText {
                        if model.text.isEmpty {
                            Text("Search loaded pages in this window only.").padding()
                        } else if model.phrase.isEmpty || model.phrase.utf8.count > 512 {
                            Text("Enter a shorter phrase.").padding()
                        } else if model.searching {
                            ProgressView().controlSize(.small).padding()
                        } else {
                            Text("No matches in loaded pages.").padding()
                        }
                    } else if rows.isEmpty {
                        Text("Check the address and try again.").padding()
                    } else {
                        ForEach(rows) { item in
                            CommandRow(item: item, selected: item.id == model.selected) {
                                choose(item.action)
                            }
                            .accessibilityIdentifier(model.pageText ? "textMatch" : "commandMatch")
                        }
                    }
                    if model.pageText && model.local.count > 1 {
                        Text("\(model.local.count) matching tabs · Use ↑ and ↓ to browse")
                            .font(.callout).foregroundStyle(theme.muted).padding(Theme.space)
                    }
                    if !model.pageText && service != nil {
                        #if PLUME_STORE
                            if allowed != nil || !model.text.isEmpty {
                                Divider().padding(.horizontal, Theme.inset)
                                SuggestionChoice(allowed: $allowed)
                            }
                        #else
                            Divider().padding(.horizontal, Theme.inset)
                            VStack(alignment: .leading, spacing: Theme.hair) {
                                Toggle("Google suggestions", isOn: $enabled)
                                    .toggleStyle(.switch)
                                    .accessibilityIdentifier("suggestions")
                                Text("Sends search phrases of two or more words to Google while you type.")
                                    .font(.callout)
                                    .foregroundStyle(theme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.space)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.inset))
                        #endif
                    }
                }
                .padding(Theme.gap)
                .foregroundStyle(theme.ink)
                .frame(maxWidth: Theme.commandWidth)
                .background(opaque ? theme.surface : theme.command, in: shape)
                .glassEffect(opaque ? .identity : .regular, in: shape)
                .overlay { shape.strokeBorder(theme.divider).allowsHitTesting(false) }
                .shadow(color: theme.shadow, radius: Theme.outer, y: Theme.inset)
                .padding(.top, top)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
            }
            .animation(still ? nil : .smooth(duration: Theme.fade), value: rows.count)
        }
        .onAppear {
            #if DEBUG
                if CommandLine.arguments.contains("-preview-text") && !model.pageText {
                    model.toggleScope()
                    model.text = "water"
                }
            #endif
        }
        .task(id: model.text) {
            let phrase = model.phrase
            guard !phrase.isEmpty else { return }
            if model.pageText {
                guard phrase.utf8.count <= 512 else { return }
                model.searching = true
                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
                let matches = await inside(phrase)
                guard !Task.isCancelled, model.pageText, phrase == model.phrase else { return }
                model.local = matches
                model.selected = matches.first?.id ?? "primary"
                model.searching = false
                return
            }
            let result = await lookup(phrase)
            guard !Task.isCancelled, !model.pageText, phrase == model.phrase else { return }
            model.installLocal(result, for: phrase)
        }
        .task(id: enabled && service != nil && !model.pageText ? model.text : nil) {
            await model.complete(service: service) { enabled }
        }
    }
}
