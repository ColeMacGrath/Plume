import SwiftUI

/// An ordinary transfer window or a private window’s temporary sheet.
struct DownloadsView: View {
    /// The list belonging to this space.
    let model: DownloadsModel
    /// Dismisses a sheet belonging to an individual private window.
    var close: (() -> Void)?
    @Environment(\.plumeTheme) private var theme
    @Environment(\.dismissWindow) private var dismiss
    @State private var clearing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.indent) {
            HStack {
                if model.privateWindow {
                    Label("Private downloads", systemImage: "theatermasks.fill").font(Theme.heading)
                } else {
                    Label("Downloads", systemImage: "arrow.down.to.line.circle.fill").font(Theme.heading)
                }
                Spacer()
                Button("Clear finished") { clearing = true }
                    .buttonStyle(.glass)
                    .disabled(
                        clearing
                            || model.previous.isEmpty
                                && !model.items.contains { $0.canRemove }
                    )
                    .help("Remove finished entries. Saved files stay on disk.")
                Button("Done") {
                    if let close { close() } else { dismiss(id: "downloads") }
                }
                .buttonStyle(.glass)
                .keyboardShortcut(.cancelAction)
            }
            if model.privateWindow {
                Text("Closing this window stops unfinished downloads and clears this list. Saved files stay on disk.")
                    .foregroundStyle(theme.muted)
            }
            if model.unavailable {
                Label("Some completed files couldn’t be listed.", systemImage: "exclamationmark.triangle")
            }
            if model.items.isEmpty && model.previous.isEmpty {
                VStack(spacing: Theme.gap) {
                    Image(systemName: "tray").font(.largeTitle).accessibilityHidden(true)
                    Text("No downloads yet.").font(Theme.title).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: Theme.gap) {
                        ForEach(model.items) { item in DownloadRow(item: item) { await model.remove(item) } }
                        ForEach(model.previous) { receipt in
                            SavedDownload(file: receipt, remove: { await model.remove(receipt) })
                                .padding(Theme.inset)
                                .background(theme.field.opacity(0.55), in: RoundedRectangle(cornerRadius: Theme.group))
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier("downloadRow")
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Downloads")
                }
                .scrollBounceBehavior(.basedOnSize)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Downloads")
            }
        }
        .padding(Theme.margin)
        .frame(
            minWidth: Theme.settings, maxWidth: .infinity, minHeight: Theme.recovery, maxHeight: .infinity,
            alignment: .topLeading
        )
        .foregroundStyle(theme.ink)
        .background(theme.surface)
        .task { await model.restore() }
        .task(id: clearing) {
            if clearing {
                await model.clear()
                clearing = false
            }
        }
    }
}

#if DEBUG
    #Preview("Transfers") { DownloadsView(model: DownloadsModel.example()) }
    #Preview { DownloadsView(model: DownloadsModel()) }
#endif
