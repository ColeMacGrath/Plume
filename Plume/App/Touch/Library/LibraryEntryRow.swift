// plume-allow: only UIPasteboard copies an address from a menu.
import SwiftUI

/// One saved address.
///
/// Swipe it, or hold it, to change or delete it.
struct LibraryEntryRow: View {
    /// The saved address.
    let entry: LibraryEntry
    /// The library on screen.
    let model: LibraryBrowser
    /// Opens the address.
    let open: () -> Void

    var body: some View {
        if let site = entry.destination {
            Button(action: open) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: entry.title).modifier(NameLines())
                        Text(verbatim: site.authority).font(.footnote).muted().lineLimit(1)
                            .truncationMode(.head)
                    }
                    Spacer(minLength: 8)
                    Group {
                        if let folder = entry.folder {
                            Label {
                                Text(verbatim: folder)
                            } icon: {
                                Image(systemName: "folder")
                            }
                        } else {
                            Text(entry.date, format: .dateTime.month().day().hour().minute())
                        }
                    }
                    .font(.footnote)
                    .muted()
                    .lineLimit(1)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .swipeActions { actions(site) }
            .contextMenu {
                Button("Copy address", systemImage: "document.on.document") { UIPasteboard.general.url = site.url }
                actions(site)
            }
        }
    }

    @ViewBuilder private func actions(_ site: WebAddress) -> some View {
        // Every one of these asks first.
        switch model.collection {
        case .history:
            Button("Delete this visit", systemImage: "trash") { model.action = .visit(entry) }.tint(.red)
            Button("Delete visits to this site", systemImage: "trash.square") {
                model.action = .erase(site, .distantPast)
            }.tint(.orange)
        case .bookmarks:
            Button("Delete bookmark", systemImage: "trash") { model.action = .forget(entry) }.tint(.red)
            Button("Edit bookmark", systemImage: "pencil") { model.action = .edit(entry) }.tint(.blue)
        case .archive:
            Button("Delete archived tab", systemImage: "trash") { model.action = .visit(entry) }.tint(.red)
        }
    }
}

#if DEBUG
    #Preview {
        List {
            LibraryEntryRow(
                entry: LibraryEntry(address: "https://birds.example/", title: "Birds"),
                model: LibraryBrowser(store: FakeLibraryStore(), space: UUID()), open: {})
        }
    }
#endif
