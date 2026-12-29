import SwiftUI

/// A sidebar button that reports when its download summary needs to stay on screen.
struct DownloadButton: View {
    /// Tells the window where this button is, so a new file can fly to it.
    nonisolated enum Place: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }

        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            value = nextValue() ?? value
        }
    }

    /// The active window’s download list.
    let model: DownloadsModel
    /// The notice that opens beside this button.
    var ticket: DownloadTicket?
    /// Releases page focus so Escape dismisses the popover instead of reaching the site.
    var prepare: () -> Bool = { true }
    /// Tells the window when the popover opens or loses its anchor.
    var onOpen: (Bool) -> Void = { _ in }
    /// Opens a private sheet instead of the shared ordinary window when provided.
    var present: (() -> Void)?
    @Environment(\.openWindow) private var openWindow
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
        Button {
            guard showing || prepare() else { return }
            ticket?.close()
            showing.toggle()
        } label: {
            DownloadRing(model: model)
        }
        .modifier(LandingBump(landings: ticket?.landings ?? 0))
        .anchorPreference(key: Place.self, value: .bounds) { $0 }
        .accessibilityLabel("Downloads")
        .help("Downloads")
        .popover(isPresented: $showing, arrowEdge: .trailing) {
            DownloadPopover(model: model) {
                showing = false
                if let present { present() } else { openWindow(id: "downloads") }
            }
        }
        .onChange(of: showing) {
            ticket?.isMuted = showing
            onOpen(showing)
        }
        .onDisappear {
            // Removing the last entry can take the button away before the popover dismisses.
            guard showing else { return }
            showing = false
            ticket?.isMuted = false
            onOpen(false)
        }
    }
}

#if DEBUG
    #Preview { DownloadButton(model: DownloadsModel()) }
#endif
