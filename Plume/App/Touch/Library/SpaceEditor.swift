import SwiftUI

/// The name and color of one space.
struct SpaceEditor: View {
    /// The space to change, or none for a new one.
    let space: SpaceListing?
    /// Saves the space, and says whether that worked.
    let save: (SpaceListing) async -> Bool
    @State private var name: String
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
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            TextField("Space name", text: $name).focused($isFocused).submitLabel(.done).onSubmit(finish)
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52))], spacing: 12) {
                    ForEach(SpaceTint.allCases, id: \.self) { item in
                        Button {
                            tint = item
                        } label: {
                            Circle().fill(item.color).frame(width: 40, height: 40)
                                .overlay {
                                    if item == tint { Image(systemName: "checkmark").foregroundStyle(.white).bold() }
                                }
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.title)
                        .accessibilityAddTraits(item == tint ? .isSelected : [])
                    }
                }
                .padding(.vertical, 6)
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
        Task { if await save(next) { dismiss() } else { hasFailed = true } }
    }
}

#if DEBUG
    #Preview {
        NavigationStack { SpaceEditor(space: nil) { _ in false } }
    }
#endif
