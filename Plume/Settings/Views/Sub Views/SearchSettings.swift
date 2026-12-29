import SwiftUI

/// Built-in searches and reviewed custom shortcuts in General settings.
struct SearchSettings: View {
    @State private var draft: SearchProvider?
    @Environment(\.plumeTheme) private var theme
    private let providers = SearchProviders.shared

    var body: some View {
        @Bindable var providers = providers
        Section {
            let engines = Picker("Default search engine", selection: $providers.choice) {
                if providers.needsChoice { Text("Not chosen").tag("") }
                ForEach(providers.all) { item in
                    Text(verbatim: "\(item.name)  ·  :\(item.shortcut)").tag(item.shortcut)
                }
            }
            // Expose each engine’s selection action using the same binding as the pop-up.
            #if os(macOS)
                engines.accessibilityRepresentation { engines.pickerStyle(.radioGroup) }
            #else
                engines
            #endif
            if providers.needsChoice {
                Label(
                    "Plume can’t read the search engine you chose. Choose one to search again.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.callout)
            }
            if let host = providers.provider(for: "")?.host {
                LabeledContent("Search destination") {
                    Text(verbatim: host).foregroundStyle(theme.ink).textSelection(.enabled)
                }
            }
            ForEach(providers.custom) { item in
                HStack {
                    Text(verbatim: ":\(item.shortcut)  ·  \(item.name)").lineLimit(1)
                    Spacer()
                    Button("Edit") { draft = item }
                    Button("Remove", role: .destructive) { providers.remove(item) }
                        .disabled(item.shortcut == providers.choice)
                }
            }
            if let value = draft {
                let entry = Binding(get: { draft ?? value }, set: { draft = $0 })
                TextField("Name", text: entry.name)
                TextField("Shortcut without the colon", text: entry.shortcut)
                TextField("HTTPS search URL", text: entry.template)
                Text(verbatim: "https://search.example/find?q=%s")
                    .font(.callout.monospaced()).foregroundStyle(theme.muted)
                if let host = value.host, providers.valid(value) {
                    LabeledContent("Search destination") { Text(verbatim: host).textSelection(.enabled) }
                } else {
                    Text("Use a unique shortcut with lowercase letters or digits and one %s in the URL.")
                        .font(.callout)
                }
                HStack {
                    Spacer()
                    Button("Cancel") { draft = nil }
                    Button("Save") {
                        providers.save(value)
                        draft = nil
                    }.disabled(!providers.valid(value))
                }
            } else {
                Button("Add Search Engine…") {
                    draft = SearchProvider(id: UUID(), name: "", shortcut: "", template: "")
                }.disabled(providers.custom.count >= 32)
            }
            Text("Use :g, :d or :b before a phrase to search once with Google, DuckDuckGo or Brave Search.")
                .font(Theme.body.weight(.medium)).foregroundStyle(theme.ink)
                .accessibilityIdentifier("searchShortcuts")
        } header: {
            Text("Search").sectionText()
        }
    }
}
