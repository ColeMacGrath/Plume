import SwiftUI

/// A sidebar target whose ring follows the active transfers without a separate timer.
struct DownloadButton: View {
    /// The active window’s download list.
    let model: DownloadsModel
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
        .anchorPreference(key: DownloadArrival.Target.self, value: .bounds) { $0 }
    }
}

#if DEBUG
    #Preview { DownloadButton(model: DownloadsModel()) }
#endif
