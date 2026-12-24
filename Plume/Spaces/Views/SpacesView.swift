import SwiftUI

/// Edits one ordered directory using a single confirmed change at a time.
struct SpacesView: View {
    /// The latest committed order.
    let items: [SpaceListing]
    /// The profile displayed in this window.
    let selected: UUID
    /// The original profile, retained for new windows.
    let initial: UUID
    /// Saves the proposed order and any explicitly confirmed removal.
    let save: ([SpaceListing], UUID?) async -> Bool
    /// Switches the presenting browser, absent when editing inside Settings.
    let choose: ((UUID) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plumeTheme) private var theme
    @State private var editing: UUID?
    @State private var name = ""
    @State private var tint: SpaceTint = .lagoon
    @State private var deletion: SpaceListing?
    @State private var submitting = false
    @State private var failed = false
    @State private var proposal: [SpaceListing] = []
    @State private var removing: UUID?
    @Namespace private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.indent) {
            HStack {
                Label("Spaces", systemImage: "square.stack.3d.up").font(.title2.bold())
                Spacer()
                if choose != nil { Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
            }
            Text("Each space has separate tabs, logins and history.").foregroundStyle(theme.muted)
            ScrollView {
                LazyVStack(spacing: Theme.gap) {
                    ForEach(items) { entry in
                        HStack(spacing: Theme.gap) {
                            let title = HStack {
                                Image(systemName: entry.id == selected ? "checkmark.circle.fill" : "circle.fill")
                                    .foregroundStyle(entry.tint.color)
                                Text(verbatim: entry.name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                            }
                            if let choose {
                                Button {
                                    dismiss()
                                    choose(entry.id)
                                } label: {
                                    title.contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("chooseSpace")
                                .accessibilityLabel(Text(verbatim: entry.name))
                                .help(Text(verbatim: entry.name))
                            } else {
                                title.accessibilityElement(children: .combine)
                                    .accessibilityLabel(Text(verbatim: entry.name))
                                    .accessibilityAddTraits(entry.id == selected ? .isSelected : [])
                            }
                            Button("Move up", systemImage: "chevron.up") { move(entry, by: -1) }
                                .disabled(items.first == entry)
                            Button("Move down", systemImage: "chevron.down") { move(entry, by: 1) }
                                .disabled(items.last == entry)
                            Button("Edit space", systemImage: "pencil") {
                                editing = entry.id
                                name = entry.name
                                tint = entry.tint
                                deletion = nil
                            }
                            Button("Delete space", systemImage: "trash") { deletion = entry }
                                .disabled(entry.id == selected || entry.id == initial)
                        }
                        .labelStyle(.iconOnly)
                        .padding(Theme.inset)
                        .background(
                            .quaternary.opacity(entry.id == selected ? 1 : 0.3), in: .rect(cornerRadius: Theme.inset))
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Spaces")
            }
            .accessibilityLabel("Spaces")
            Divider()
            if let deletion {
                Text(verbatim: deletion.name).bold()
                Text(
                    "Delete this space, including all tabs, site data, permissions, bookmarks and history? Saved files stay."
                )
                Text(
                    "Its saved passwords and passkeys are deleted too. Without another way to sign in, you can lose access to those accounts."
                )
                .bold()
                HStack {
                    Button("Cancel") { self.deletion = nil }
                    Button("Delete space", role: .destructive) {
                        submit(items.filter { $0.id != deletion.id }, removing: deletion.id)
                    }
                }
            } else {
                TextField("Space name", text: $name).textFieldStyle(.roundedBorder).accessibilityIdentifier("spaceName")
                    .accessibilityLabel("Space name")
                    .onSubmit { apply() }
                HStack(spacing: Theme.gap) {
                    ForEach(SpaceTint.allCases, id: \.self) { item in
                        Button {
                            tint = item
                        } label: {
                            Circle().fill(item.color).frame(width: Theme.row, height: Theme.row)
                                .overlay {
                                    if item == tint {
                                        Image(systemName: "checkmark").foregroundStyle(.white).bold()
                                            .matchedGeometryEffect(id: "choice", in: palette)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.title)
                        .help(Text(item.title))
                    }
                    Spacer()
                    if editing != nil { Button("Cancel") { reset() } }
                    Button {
                        apply()
                    } label: {
                        if editing == nil { Text("Add space") } else { Text("Save changes") }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if failed {
                Text(
                    "Couldn’t save. Use a unique name. To delete a space, close its windows. If Chromium data is pending removal, restart Plume and try again."
                )
                .font(.callout)
            }
        }
        .padding(Theme.margin)
        .frame(minWidth: Theme.settings, idealWidth: Theme.commandWidth, minHeight: Theme.commandHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Spaces")
        .disabled(submitting)
        .interactiveDismissDisabled(submitting)
        .task(id: submitting) {
            guard submitting else { return }
            failed = !(await save(proposal, removing))
            if !failed { reset() }
            submitting = false
        }
    }

    private func apply() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !submitting else { return }
        var next = items
        if let editing {
            guard let index = items.firstIndex(where: { $0.id == editing }) else {
                reset()
                failed = true
                return
            }
            next[index].name = trimmed
            next[index].tint = tint
        } else {
            next.append(SpaceListing(SpaceDetails(id: UUID(), name: trimmed, position: items.count, tint: tint)))
        }
        submit(next)
    }

    private func move(_ entry: SpaceListing, by direction: Int) {
        guard let index = items.firstIndex(of: entry), items.indices.contains(index + direction) else { return }
        var next = items
        next.swapAt(index, index + direction)
        submit(next)
    }

    private func submit(_ order: [SpaceListing], removing id: UUID? = nil) {
        guard !submitting else { return }
        proposal = order
        removing = id
        submitting = true
    }

    private func reset() {
        name = ""
        tint = .lagoon
        editing = nil
        deletion = nil
        failed = false
    }
}

extension SpaceTint {
    /// The swatch used for the profile marker and tinted material.
    var color: Color {
        switch self {
        case .lagoon: Color(.sRGB, red: 0.10, green: 0.44, blue: 0.42)
        case .ocean: Color(.sRGB, red: 0.11, green: 0.37, blue: 0.67)
        case .iris: Color(.sRGB, red: 0.43, green: 0.30, blue: 0.72)
        case .amber: Color(.sRGB, red: 0.67, green: 0.35, blue: 0.06)
        case .rose: Color(.sRGB, red: 0.68, green: 0.19, blue: 0.37)
        }
    }

    /// The spoken name of this accent.
    var title: LocalizedStringResource {
        switch self {
        case .lagoon: "Lagoon"
        case .ocean: "Ocean"
        case .iris: "Iris"
        case .amber: "Amber"
        case .rose: "Rose"
        }
    }
}
