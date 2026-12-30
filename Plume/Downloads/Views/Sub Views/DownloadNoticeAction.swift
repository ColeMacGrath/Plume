import SwiftUI

/// What a person can do about the files of the notice.
struct DownloadNoticeAction: View {
    /// The files it acts on.
    let ticket: DownloadTicket
    /// What it offers for them.
    let state: DownloadTicket.State
    /// Turns true when no saved file is there anymore.
    @Binding var isMissing: Bool
    @State private var isBusy = false

    var body: some View {
        Group {
            switch state {
            case .running:
                Button("Hide", systemImage: "xmark") { ticket.close() }.help("Hide")
            case .saved:
                Button("Show in Finder", systemImage: "magnifyingglass") { perform(reveal) }.help("Show in Finder")
            case .failed:
                if let item = ticket.retryable {
                    Button("Retry", systemImage: "arrow.clockwise") {
                        perform {
                            await item.tryAgain()
                            ticket.wait()
                        }
                    }
                    .help("Retry")
                } else {
                    Button("Hide", systemImage: "xmark") { ticket.close() }.help("Hide")
                }
            }
        }
        .buttonStyle(QuietButtonStyle())
        .labelStyle(.iconOnly)
        .disabled(isBusy)
    }

    private func perform(_ action: @escaping () async -> Void) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            await action()
            isBusy = false
        }
    }

    /// Selects every file that is still the one Plume saved.
    private func reveal() async {
        var files: [URL] = []
        for item in ticket.items {
            if let url = try? await item.receipt?.verified() { files.append(url) }
        }
        isMissing = files.isEmpty
        guard !files.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(files)
        ticket.close()
    }
}
