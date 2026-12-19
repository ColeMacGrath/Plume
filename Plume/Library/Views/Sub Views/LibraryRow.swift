import SwiftUI

/// One saved destination with a separate site label and explicit management actions.
struct LibraryRow: View {
    /// The stored value used for optimistic edits.
    let entry: LibraryEntry
    /// The current library session.
    let model: LibraryBrowser
    /// Visits only a validated HTTPS address.
    let open: (WebAddress) -> Void
    @Environment(\.plumeTheme) private var theme
    @State private var hovering = false

    var body: some View {
        if let site = entry.destination {
            HStack(spacing: Theme.inset) {
                Button {
                    open(site)
                } label: {
                    HStack(spacing: Theme.inset) {
                        Image(
                            systemName: model.collection == .history
                                ? "clock" : model.collection == .archive ? "archivebox" : "bookmark"
                        )
                        .foregroundStyle(theme.accent).accessibilityHidden(true)
                        .frame(width: Theme.badge, height: Theme.badge).background(theme.field, in: Circle())
                        VStack(alignment: .leading, spacing: Theme.hair) {
                            Text(verbatim: entry.title).font(Theme.body.bold()).lineLimit(1)
                            Text(verbatim: site.authority).monospaced().lineLimit(1).truncationMode(.head)
                        }
                        Spacer()
                        if let folder = entry.folder {
                            Text(verbatim: folder).lineLimit(1).frame(maxWidth: Theme.commandHost)
                        } else {
                            Text(entry.date, format: .dateTime.month().day().hour().minute()).font(.callout)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: entry.address))
                .accessibilityIdentifier("libraryDestination")
                if model.collection == .history {
                    Menu("Delete history", systemImage: "ellipsis.circle") {
                        Button("Delete this visit") { model.action = .visit(entry) }
                        Button("Delete visits to this site") { model.action = .erase(site, .distantPast) }
                    }
                    .menuStyle(.button)
                    .accessibilityIdentifier("visitActions")
                } else if model.collection == .archive {
                    Button("Delete archived tab", systemImage: "trash") { model.action = .visit(entry) }
                } else {
                    Button("Edit bookmark", systemImage: "pencil") { model.action = .edit(entry) }
                    Button("Delete bookmark", systemImage: "trash") { model.action = .forget(entry) }
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .padding(.horizontal, Theme.gap)
            .padding(.vertical, Theme.status)
            .background(hovering ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.inset))
            .onHover { hovering = $0 }
        }
    }
}

#if DEBUG
    #Preview("Long") {
        LibraryRow(
            entry: LibraryEntry(address: "https://shore.example", title: String(repeating: "Tides ", count: 90)),
            model: LibraryBrowser(store: FakeLibraryStore(), space: UUID())
        ) { _ in }
    }
#endif
