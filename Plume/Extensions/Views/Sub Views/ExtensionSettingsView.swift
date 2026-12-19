import SwiftUI

/// Presents one extension’s settings using the current Plume space.
struct ExtensionSettingsView: View {
    /// The name supplied by Plume’s verified provider list.
    let addon: BrowserAddon
    /// The document retained by this tab as the person switches pages.
    let options: ExtensionOptions
    /// Closes this transient tab.
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.indent) {
                Image(systemName: "puzzlepiece.extension").foregroundStyle(.tint).accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(verbatim: addon.name).font(.headline)
                    Text("Settings are separate from Safari.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done", action: close)
                    .buttonStyle(.glass)
            }
            .padding(Theme.indent)
            Divider()
            ZStack {
                if !options.unavailable {
                    OptionsDocument(options: options)
                    if options.loading { ProgressView().controlSize(.small) }
                } else {
                    ContentUnavailableView("This page couldn’t open.", systemImage: "puzzlepiece.extension")
                        .lineLimit(nil)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
    }
}
