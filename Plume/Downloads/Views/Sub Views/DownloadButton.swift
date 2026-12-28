import SwiftUI

/// A sidebar button that reports when its download summary needs to stay on screen.
struct DownloadButton: View {
    /// The active window’s download list.
    let model: DownloadsModel
    /// Releases page focus so Escape dismisses the popover instead of reaching the site.
    var prepare: () -> Bool = { true }
    /// Tells the window when the popover opens or loses its anchor.
    var onOpen: (Bool) -> Void = { _ in }
    /// Opens a private sheet instead of the shared ordinary window when provided.
    var present: (() -> Void)?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.plumeTheme) private var theme
    @State private var showing = false

    var body: some View {
        Group {
            if model.hasEntries { control }
        }
        #if DEBUG
            .task {
                if CommandLine.arguments.contains("-preview-transfers") { openWindow(id: "downloads") }
            }
        #endif
    }

    private var control: some View {
        let running = model.items.filter { $0.phase == .running }
        let progress = running.reduce(0.0) { $0 + ($1.progress ?? 0) } / Double(max(1, running.count))
        return Button {
            guard showing || prepare() else { return }
            showing.toggle()
        } label: {
            ZStack {
                Image(systemName: "arrow.down.to.line")
                if !running.isEmpty {
                    Circle().stroke(theme.divider, lineWidth: Theme.rule)
                    Circle().trim(from: 0, to: max(0.03, progress))
                        .stroke(theme.accent, lineWidth: Theme.hair).rotationEffect(.degrees(-90))
                }
            }
            .frame(width: Theme.outer, height: Theme.outer)
        }
        .accessibilityLabel("Downloads")
        .help("Downloads")
        .popover(isPresented: $showing, arrowEdge: .trailing) {
            DownloadPopover(model: model) {
                showing = false
                if let present { present() } else { openWindow(id: "downloads") }
            }
        }
        .onChange(of: showing) { onOpen(showing) }
        .onDisappear {
            // Removing the last entry can take the button away before the popover dismisses.
            guard showing else { return }
            showing = false
            onOpen(false)
        }
    }
}

#if DEBUG
    #Preview { DownloadButton(model: DownloadsModel()) }
#endif
