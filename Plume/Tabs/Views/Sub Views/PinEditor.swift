import SwiftUI
import UniformTypeIdentifiers

/// Edits an ordinary pin’s name, icon and address without opening its website.
struct PinEditor: View {
    private let model: TabsModel
    private let pin: Tab
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plumeTheme) private var theme
    @State private var reset = false
    @State private var name: String
    @State private var address: String
    @State private var artwork: PinArtwork?
    @State private var choosing = false
    @State private var file: URL?
    @State private var failed = false
    @State private var stale = false
    @FocusState private var focus: Field?

    private enum Field { case name, address }

    /// Takes an immutable copy to detect concurrent changes before saving.
    ///
    /// - Parameters:
    ///   - model: The window that owns the pin.
    ///   - pin: The original pin offered in its context menu.
    init(model: TabsModel, pin: Tab) {
        self.model = model
        self.pin = pin
        _name = State(initialValue: pin.customName ?? "")
        _address = State(initialValue: pin.savedAddress?.url.absoluteString ?? "")
        _artwork = State(initialValue: pin.artwork)
    }

    private var tooLong: Bool { name.unicodeScalars.count > 64 }

    /// The saved address while its text is untouched, so opening the editor never rewrites it.
    private var destination: WebAddress? {
        address == pin.savedAddress?.url.absoluteString ? pin.savedAddress : Tab.pinDestination(address)
    }

    private func save() {
        guard !tooLong, file == nil, !stale, let destination else { return }
        if model.customize(pin, name: name, artwork: artwork, address: destination) {
            dismiss()
        } else {
            stale = true
        }
    }

    private func field(
        _ text: Binding<String>, label: LocalizedStringResource, identifier: String, prompt: String, focused: Bool
    ) -> some View {
        SearchField(
            draft: text, send: save, down: { false }, cancel: { dismiss() }, identifier: identifier, prompt: prompt
        )
        .accessibilityLabel(Text(label))
        .padding(Theme.gap)
        .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.gap))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.gap)
                .strokeBorder(focused ? theme.accent : theme.divider, lineWidth: focused ? Theme.hair : Theme.rule)
                .allowsHitTesting(false)
        }
    }

    var body: some View {
        let site = destination?.authority ?? pin.savedAddress?.authority ?? ""
        let moved = site != pin.savedAddress?.authority
        let fallback = (moved ? nil : pin.pinTitle) ?? PageDecoration.caption(title: nil, site: site)
        VStack(alignment: .leading, spacing: Theme.indent) {
            HStack(spacing: Theme.group) {
                TabIcon(
                    badge: moved ? PageDecoration() : model.decoration(for: pin.id), site: site,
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
                field($name, label: "Pin name", identifier: "pinName", prompt: fallback, focused: focus == .name)
                    .id(reset)
                    .focused($focus, equals: .name)
                if tooLong { Text("Use up to 64 characters.").font(.callout) }
            }
            VStack(alignment: .leading, spacing: Theme.gap) {
                Text("Address").font(.headline)
                field(
                    $address, label: "Address", identifier: "pinAddress", prompt: "https://",
                    focused: focus == .address
                )
                .id(reset)
                .focused($focus, equals: .address)
                if destination == nil {
                    Text("Check the address and try again.").font(.callout)
                } else if moved, pin.state != .closed {
                    Text("The open page stays. The pin uses this address the next time it opens.").font(.callout)
                }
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
                    address = pin.savedAddress?.url.absoluteString ?? ""
                    failed = false
                    reset.toggle()
                }
                .disabled(file != nil)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(file != nil || stale || tooLong || destination == nil)
            }
        }
        .padding(Theme.outer)
        .frame(width: 420)
        .defaultFocus($focus, .name)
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
