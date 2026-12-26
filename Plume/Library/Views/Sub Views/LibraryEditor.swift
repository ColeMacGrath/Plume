import SwiftUI

/// A local bookmark form or a confirmation for a precisely described deletion.
struct LibraryEditor: View {
    /// The presenting window’s collections.
    let model: LibraryBrowser
    /// The frozen action and original record.
    let action: LibraryBrowser.Action
    @State private var title = ""
    @State private var address = ""
    @State private var folder = ""
    @State private var removeData = false
    @State private var group: WebsiteRemoval?
    @State private var busy = false
    @State private var failed = false
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.indent) {
            switch action {
            case .edit:
                Label("Bookmark", systemImage: "bookmark").font(Theme.heading)
                TextField("Name", text: $title)
                TextField("HTTPS address", text: $address).accessibilityIdentifier("bookmarkAddress")
                TextField("Folder (optional)", text: $folder).accessibilityIdentifier("bookmarkFolder")
                Text("The full address is saved, including any query.").font(Theme.note)
            case .visit(let item):
                if model.collection == .archive {
                    Text("Delete this archived tab?").font(Theme.title)
                } else {
                    Text("Delete this visit?").font(Theme.title)
                }
                Text(verbatim: item.address).lineLimit(3).truncationMode(.middle)
                Text(item.date.formatted(date: .long, time: .standard))
            case .forget(let item):
                Text("Delete this bookmark?").font(Theme.title)
                Text(verbatim: item.address).lineLimit(3).truncationMode(.middle)
            case .erase(let site, let date):
                Text("Delete history?").font(Theme.title)
                if let site {
                    Text("All visits to this exact site in this space")
                    Text(verbatim: site.authority).font(Theme.host).textSelection(.enabled)
                    if checking {
                        Text("Looking for website data…")
                    } else if let group {
                        Toggle("Also clear website data", isOn: $removeData)
                        Text(verbatim: group.domain).font(Theme.host)
                        Text("This includes related subdomains and can sign you out. Open tabs may save data again.")
                    } else {
                        Text("No matching website data group found.")
                    }
                } else if date == .distantPast {
                    Text("All visits in this space, including those outside the current search.")
                } else {
                    Text("All sites in this space since")
                    Text(date.formatted(date: .long, time: .standard)).bold()
                }
                Text("Matching archived tabs are deleted too. Closed tabs can’t be reopened.").font(Theme.note)
                Text("This can’t be undone. Bookmarks and separate backups stay intact.").font(Theme.note)
            }
            if failed {
                Label(
                    "Couldn’t save. Check the details or reopen the library.", systemImage: "exclamationmark.triangle")
            }
            HStack {
                Button("Cancel") { model.action = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                if case .edit = action {
                    Button("Save") { busy = true }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Delete", role: .destructive) { busy = true }.disabled(checking)
                }
            }
            .buttonStyle(.glass)
        }
        .padding(Theme.outer)
        #if os(macOS)
            .frame(width: Theme.commandHeight)
        #endif
        .textFieldStyle(.roundedBorder)
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .task {
            switch action {
            case .edit(let old):
                address = old?.address ?? model.current?.url.absoluteString ?? ""
                title = old?.title ?? ""
                folder = old?.folder ?? ""
            case .erase(let site?, _):
                checking = true
                group = await model.lookup(site)
                checking = false
            default: break
            }
        }
        .task(id: busy) {
            guard busy else { return }
            do {
                var entry: LibraryEntry?
                if case .edit(let old) = action {
                    let name = title.trimmingCharacters(in: .whitespaces)
                    let category = folder.trimmingCharacters(in: .whitespaces)
                    var record = LibraryEntry(
                        id: old?.id ?? UUID(), address: address.trimmingCharacters(in: .whitespaces),
                        title: name, date: old?.date ?? .now,
                        folder: category.isEmpty ? nil : category)
                    if name.isEmpty { record.title = record.destination?.authority ?? "" }
                    if old?.address == record.address { record.picture = old?.picture }
                    try record.validate()
                    entry = record
                }
                try await model.apply(action, value: entry, group: removeData ? group : nil)
            } catch {
                busy = false
                failed = true
            }
        }
    }
}

#if DEBUG
    #Preview {
        LibraryEditor(model: LibraryBrowser(store: FakeLibraryStore(), space: UUID()), action: .edit(nil))
    }
    #Preview("Clear") {
        LibraryEditor(
            model: LibraryBrowser(store: FakeLibraryStore(), space: UUID()), action: .erase(nil, .distantPast))
    }
#endif
