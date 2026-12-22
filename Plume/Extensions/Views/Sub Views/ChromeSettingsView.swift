import AppKit
import SwiftUI

/// Presents a page that belongs to a Chrome extension, such as its settings, in its own tab.
struct ChromeSettingsView: View {
    /// The document retained by this tab as the person switches pages.
    let panel: ChromePanel
    /// Closes this transient tab.
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.indent) {
                Image(systemName: "puzzlepiece.extension").foregroundStyle(.tint).accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(verbatim: panel.details.name).font(.headline)
                    Text("Used in Chromium tabs").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done", action: close)
                    .buttonStyle(.glass)
            }
            .padding(Theme.indent)
            Divider()
            ZStack {
                if panel.unavailable {
                    ContentUnavailableView("This page couldn’t open.", systemImage: "puzzlepiece.extension")
                        .lineLimit(nil)
                } else {
                    ChromePage(view: panel.view)
                    if panel.loading { ProgressView().controlSize(.small) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
    }
}

/// Borrows the retained page without recreating it when the tab changes.
private struct ChromePage: NSViewRepresentable {
    let view: ChromiumView

    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}
