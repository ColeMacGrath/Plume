import SwiftUI

/// The name of the file and what happens to it, apart from the glass so a new speed redraws only this.
struct DownloadNoticeWords: View {
    /// The files it names.
    let ticket: DownloadTicket
    /// What it says about them.
    let state: DownloadTicket.State
    /// Whether the saved files are gone.
    let isMissing: Bool
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.compact) {
            Group {
                if ticket.items.count == 1, let item = ticket.items.first {
                    if let name = item.name { Text(verbatim: name) } else { Text("Download started") }
                } else {
                    Text("\(ticket.items.count) files")
                }
            }
            .font(Theme.body.bold()).lineLimit(1).truncationMode(.middle)
            detail.font(.callout).foregroundStyle(theme.muted)
            if state == .running { DownloadNoticeBar(ticket: ticket) }
        }
    }

    @ViewBuilder private var detail: some View {
        switch state {
        case .running:
            if let item = ticket.items.first {
                HStack(spacing: Theme.status) {
                    Text(verbatim: item.site).lineLimit(1).truncationMode(.head)
                    if ticket.items.count == 1 {
                        if let status = item.phase.status {
                            Text(status)
                        } else if let rate = item.bytesPerSecond {
                            Text("\(rate.formatted(.byteCount(style: .file)))/s").monospacedDigit().fixedSize()
                        }
                    }
                }
            }
        case .saved:
            if isMissing {
                Text("File missing or no longer verified.")
            } else if let folder = ticket.folder {
                Text("Saved to \(folder)").lineLimit(1).truncationMode(.middle)
            } else {
                Text("Saved")
            }
        case .failed:
            Text("The download stopped. Not saved.").fixedSize(horizontal: false, vertical: true)
        }
    }
}
