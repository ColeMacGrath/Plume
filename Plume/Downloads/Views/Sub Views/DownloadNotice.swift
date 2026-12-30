import SwiftUI

/// The short notice beside the Downloads button: which file began, arrived or failed.
struct DownloadNotice: View {
    /// What it says.
    let ticket: DownloadTicket
    @Environment(\.appearsActive) private var active
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var isMissing = false

    var body: some View {
        let solid = opaque || theme.increased || !active
        let shape = RoundedRectangle(cornerRadius: Theme.windowRadius)
        if let state = ticket.state {
            HStack(spacing: Theme.space) {
                Image(systemName: symbol(state))
                    .font(.title2)
                    .foregroundStyle(state == .failed ? theme.hangUp : theme.accent)
                    .contentTransition(still ? .identity : .symbolEffect(.replace))
                    .frame(width: Theme.row, height: Theme.row)
                    .accessibilityHidden(true)
                DownloadNoticeWords(ticket: ticket, state: state, isMissing: isMissing)
                Spacer(minLength: 0)
                DownloadNoticeAction(ticket: ticket, state: state, isMissing: $isMissing)
            }
            .padding(.horizontal, Theme.group)
            .padding(.vertical, Theme.inset)
            .frame(width: Theme.ticket)
            .frame(minHeight: Theme.ticketHeight)
            .foregroundStyle(theme.ink)
            .background(solid ? theme.surface : .clear, in: shape)
            .glassEffect(solid ? .identity : .regular.tint(theme.tint), in: shape)
            .overlay { shape.strokeBorder(theme.divider, lineWidth: Theme.rule).allowsHitTesting(false) }
            .contentShape(shape)
            .onHover { ticket.isHeld = $0 }
            .onDisappear { ticket.isHeld = false }
            .onChange(of: ticket.landings) { isMissing = false }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Downloads")
            .accessibilityIdentifier("downloadNotice")
        }
    }

    private func symbol(_ state: DownloadTicket.State) -> String {
        switch state {
        case .running: "arrow.down.circle"
        case .saved: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }
}

#if DEBUG
    #Preview {
        @Previewable @State var ticket = DownloadTicket()
        DownloadNotice(ticket: ticket).padding()
            .task {
                ticket.begin(DownloadsModel.example().items.filter { $0.phase == .running })
                ticket.land()
            }
    }
#endif
