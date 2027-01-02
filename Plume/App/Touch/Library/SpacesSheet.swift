import SwiftUI

/// Every space: open it with a tap, or order, rename, color or delete it.
struct SpacesSheet: View {
    /// The window.
    let stage: Stage
    @State private var deleting: SpaceListing?
    @State private var editing: SpaceListing?
    @State private var isBusy = false
    @State private var hasFailed = false
    @Environment(\.dismiss) private var dismiss

    private var directory: SpaceDirectory { stage.browser.root.directory }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(directory.listings) { row($0) }.onMove(perform: move)
                } footer: {
                    Text("Each space has separate tabs, logins and history.").muted()
                }
                if hasFailed {
                    Label("Couldn’t save. Use a unique name, and try again.", systemImage: "exclamationmark.triangle")
                } else if directory.cleanupPending {
                    Label(
                        "Some settings of a deleted space are still on this device. Plume removes them when it opens again.",
                        systemImage: "exclamationmark.triangle")
                }
            }
            .disabled(isBusy)
            .navigationDestination(item: $editing) { space in SpaceEditor(space: space) { await save($0) } }
            .navigationTitle("Spaces")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark", role: .close) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        SpaceEditor(space: nil) { await save($0) }
                    } label: {
                        Label("Add space", systemImage: "plus")
                    }
                }
            }
            .alert(Text("Delete “\(deleting?.name ?? "")”?"), isPresented: isDeleting, presenting: deleting) { space in
                Button("Cancel", role: .cancel) {}
                Button("Delete space", role: .destructive) { Task { await delete(space) } }
            } message: { _ in
                Text(
                    "Delete this space, including all tabs, site data, permissions, bookmarks and history? Saved files stay."
                )
            }
        }
        .interactiveDismissDisabled(isBusy)
    }

    private var isDeleting: Binding<Bool> {
        Binding {
            deleting != nil
        } set: {
            if !$0 { deleting = nil }
        }
    }

    private func row(_ space: SpaceListing) -> some View {
        let isCurrent = space.id == stage.browser.space.id
        return HStack(spacing: 0) {
            Button {
                open(space)
            } label: {
                HStack(spacing: 12) {
                    LetterIcon(letter: TouchSpace(space).letter, color: space.tint.color, side: 30, icon: space.icon)
                    Text(verbatim: space.name).modifier(NameLines())
                    Spacer(minLength: 0)
                    if isCurrent { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: space.name))
            .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { open(space) }
            .accessibilityIdentifier("openSpace")
            Button("Edit space", systemImage: "pencil") { editing = space }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .accessibilityLabel("Edit \(space.name)")
        }
        .swipeActions {
            if !isCurrent, space.id != directory.initial {
                Button("Delete space", systemImage: "trash") { deleting = space }.tint(.red)
            }
        }
    }

    /// Closes the list and shows the space, like a choice in the strip.
    private func open(_ space: SpaceListing) {
        dismiss()
        guard space.id != stage.browser.space.id else { return }
        let start = stage.isMac ? CGPoint(x: stage.pageArea.minX, y: 170) : stage.frame(.spaces).center
        stage.show(TouchSpace(space), from: start)
    }

    private func move(from: IndexSet, to: Int) {
        var next = directory.listings
        next.move(fromOffsets: from, toOffset: to)
        Task { await save(next, removing: nil) }
    }

    /// Adds a space, or keeps the new name and color of a known one.
    private func save(_ space: SpaceListing) async -> Bool {
        var next = directory.listings
        if let index = next.firstIndex(where: { $0.id == space.id }) {
            guard editing == next[index] else { return false }
            next[index] = space
        } else {
            guard editing == nil else { return false }
            next.append(space)
        }
        return await save(next, removing: nil)
    }

    private func delete(_ space: SpaceListing) async {
        await stage.browser.release(space.id)
        await save(directory.listings.filter { $0.id != space.id }, removing: space.id)
    }

    @discardableResult private func save(_ order: [SpaceListing], removing id: UUID?) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        let isSaved = await directory.save(order, removing: id)
        isBusy = false
        hasFailed = !isSaved
        stage.browser.refresh()
        return isSaved
    }
}

#if DEBUG
    #Preview {
        TouchPreview { SpacesSheet(stage: $0) }
    }
#endif
