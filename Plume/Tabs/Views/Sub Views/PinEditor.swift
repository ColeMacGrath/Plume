import SwiftUI
import UniformTypeIdentifiers

/// Edits an ordinary pin without opening its website or changing the saved destination.
struct PinEditor: View {
    private let model: TabsModel
    private let pin: Tab
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plumeTheme) private var theme
    @State private var reset = false
    @State private var name: String
    @State private var artwork: PinArtwork?
    @State private var choosing = false
    @State private var file: URL?
    @State private var failed = false
    @State private var stale = false
    @FocusState private var focused: Bool

    /// Takes an immutable copy to detect concurrent changes before saving.
    ///
    /// - Parameters:
    ///   - model: The window that owns the pin.
    ///   - pin: The original pin offered in its context menu.
    init(model: TabsModel, pin: Tab) {
        self.model = model
        self.pin = pin
        _name = State(initialValue: pin.customName ?? "")
        _artwork = State(initialValue: pin.artwork)
    }

    private var tooLong: Bool { name.unicodeScalars.count > 64 }

    private func save() {
        guard !tooLong, file == nil, !stale else { return }
        if model.customize(pin, name: name, artwork: artwork) { dismiss() } else { stale = true }
    }

    var body: some View {
        let site = pin.savedAddress?.authority ?? ""
        let fallback = pin.pinTitle ?? PageDecoration.caption(title: nil, site: site)
        VStack(alignment: .leading, spacing: Theme.indent) {
            HStack(spacing: Theme.group) {
                TabIcon(
                    badge: model.decoration(for: pin.id), site: site,
                    pinTitle: Tab.cleanPinTitle(name) ?? fallback, artwork: artwork
                )
                .scaleEffect(2)
                .frame(width: Theme.icon * 2, height: Theme.icon * 2)
                VStack(alignment: .leading, spacing: Theme.compact) {
                    Text("Edit Pin").font(.title2.bold())
                    Text(verbatim: site).foregroundStyle(.primary).lineLimit(1).truncationMode(.head)
                }
            }
            VStack(alignment: .leading, spacing: Theme.gap) {
                Text("Pin name").font(.headline)
                SearchField(
                    draft: $name, send: save, down: { false }, cancel: { dismiss() },
                    identifier: "pinName", prompt: fallback
                )
                .id(reset)
                .focused($focused)
                .accessibilityLabel("Pin name")
                .padding(Theme.gap)
                .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.gap))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.gap)
                        .strokeBorder(
                            focused ? theme.accent : theme.divider, lineWidth: focused ? Theme.hair : Theme.rule
                        )
                        .allowsHitTesting(false)
                }
                if tooLong { Text("Use up to 64 characters.").font(.callout) }
            }
            HStack {
                Button("Choose Image…") { choosing = true }
                if artwork != nil {
                    Button("Use Website Icon") {
                        artwork = nil
                        failed = false
                    }
                }
                if file != nil { ProgressView().controlSize(.small) }
            }
            .disabled(file != nil)
            if failed {
                Text("Choose a PNG, JPEG or HEIC image up to 8 MB.").font(.callout)
            }
            if stale {
                Text("This pin changed. Reopen the editor to try again.").font(.callout)
            }
            Divider()
            HStack {
                Button("Reset") {
                    name = ""
                    artwork = nil
                    failed = false
                    reset.toggle()
                }
                .disabled(file != nil)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(file != nil || stale || tooLong)
            }
        }
        .padding(Theme.outer)
        .frame(width: 420)
        .defaultFocus($focused, true)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.png, .jpeg, .heic]) { result in
            file = try? result.get()
            failed = file == nil
        }
        .task(id: file) {
            guard let file else { return }
            let image = await PinArtwork.load(file)
            guard !Task.isCancelled, self.file == file else { return }
            if let image { artwork = image }
            failed = image == nil
            self.file = nil
        }
    }
}
