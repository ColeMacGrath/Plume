import SwiftUI

/// The name, mark and color of one space.
struct SpaceEditor: View {
    /// The space to change, or none for a new one.
    let space: SpaceListing?
    /// Saves the space, and says whether that worked.
    let save: (SpaceListing) async -> Bool
    @State private var name: String
    @State private var icon: SpaceIcon?
    @State private var tint: SpaceTint
    @State private var hasFailed = false
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    /// Starts with the values of a space.
    init(space: SpaceListing?, save: @escaping (SpaceListing) async -> Bool) {
        self.space = space
        self.save = save
        _name = State(initialValue: space?.name ?? "")
        _tint = State(initialValue: space?.tint ?? .lagoon)
        _icon = State(initialValue: space?.icon)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            TextField("Space name", text: $name).focused($isFocused).submitLabel(.done).onSubmit(finish)
            Section {
                SpacePalette(tint: $tint)
                SpaceIconPicker(icon: $icon, tint: tint)
            } header: {
                Text("Color").muted()
            }
            if hasFailed {
                Label("Couldn’t save. Use a unique name, and try again.", systemImage: "exclamationmark.triangle")
            }
        }
        .navigationTitle(space == nil ? "New space" : "Edit space")
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", systemImage: "checkmark", role: .confirm, action: finish).disabled(trimmed.isEmpty)
            }
        }
        .onAppear { isFocused = space == nil }
    }

    private func finish() {
        guard !trimmed.isEmpty else { return }
        var next = space ?? SpaceListing(SpaceDetails(id: UUID(), name: trimmed, position: 0, tint: tint))
        next.name = trimmed
        next.tint = tint
        next.icon = icon
        Task { if await save(next) { dismiss() } else { hasFailed = true } }
    }
}

#if DEBUG
    #Preview {
        NavigationStack { SpaceEditor(space: nil) { _ in false } }
    }
#endif
