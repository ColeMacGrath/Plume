import SwiftUI

/// Shows where a new file goes: it flies to the Downloads button, and a short notice there names it.
///
/// With the sidebar hidden, a button appears in the corner for as long as the notice stays.
struct DownloadArrival: View {
    /// The current ordinary space or private window’s transfers.
    let model: DownloadsModel
    /// The notice of this window.
    let ticket: DownloadTicket
    /// The Downloads button, if the sidebar shows it.
    let button: Anchor<CGRect>?
    /// Whether the sidebar is on screen.
    let isDocked: Bool
    /// Where the sidebar ends, so the notice never covers its other buttons.
    let edge: () -> CGFloat
    /// Shows the sidebar over the page.
    let reveal: () -> Void
    /// Learns when the notice opens or closes, so a panel over the page can stay for it.
    let onOpen: (Bool) -> Void
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var flights: [DownloadFlight.Path] = []

    var body: some View {
        GeometryReader { area in
            // Without a button to fly to, a file still needs a place to land.
            let place = isDocked ? button : nil
            let home = place.map { area[$0] } ?? corner(of: area.size)
            let middle = CGPoint(x: home.midX, y: home.midY)
            ZStack(alignment: .topLeading) {
                if place == nil, !flights.isEmpty || ticket.isOpen {
                    DownloadLanding(model: model, landings: ticket.landings, action: reveal)
                        .position(middle)
                        .transition(OpacityTransition().combined(with: ScaleTransition(still ? 1 : 0.6)))
                }
                ForEach(flights) { path in
                    DownloadFlight(path: path, end: middle) {
                        flights.removeAll { $0.id == path.id }
                        ticket.land()
                    }
                }
                if ticket.isOpen {
                    let start = max(home.maxX, place == nil ? 0 : edge()) + Theme.space
                    let half = Theme.ticketHeight / 2 + Theme.gap
                    DownloadNotice(ticket: ticket)
                        .transition(NoticeEntrance(still: still))
                        .position(
                            x: start + Theme.ticket / 2,
                            y: min(max(middle.y, half), max(half, area.size.height - half)))
                }
            }
            .animation(
                still ? .easeOut(duration: Theme.fade) : .spring(duration: Theme.bump, bounce: 0.25),
                value: ticket.isOpen
            )
            .animation(.easeOut(duration: Theme.fade), value: flights.isEmpty)
            .onChange(of: model.news.count, initial: true) { follow(in: area) }
            .onChange(of: active) { follow(in: area) }
        }
        .onChange(of: ticket.isOpen) { onOpen(ticket.isOpen) }
        .onChange(of: ObjectIdentifier(model)) {
            // Another space has its own downloads.
            flights = []
            ticket.close()
        }
    }

    /// Where a file lands while the sidebar is hidden.
    private func corner(of size: CGSize) -> CGRect {
        CGRect(
            x: Theme.margin, y: size.height - Theme.margin - Theme.landing, width: Theme.landing, height: Theme.landing)
    }

    /// Takes what happened since the last look, if this is the window in front.
    private func follow(in area: GeometryProxy) {
        guard active else { return }
        let news = model.takeNews(), new = news.filter { !$0.ended }.map(\.item)
        if !new.isEmpty, !ticket.isMuted {
            ticket.begin(new)
            if still {
                ticket.land()
            } else {
                let start = origin(in: area)
                flights += (0..<min(new.count, Theme.flights)).map {
                    DownloadFlight.Path(start: start, delay: Double($0) * Theme.flightGap)
                }
            }
        }
        for item in news where item.ended && !ticket.isMuted { ticket.end(item.item) }
    }

    /// The pointer, which just clicked the link or an answer, or the middle of the page for a file that came by itself.
    private func origin(in area: GeometryProxy) -> CGPoint {
        let middle = CGPoint(x: area.size.width / 2, y: area.size.height / 2)
        guard let window = NSApp.mainWindow, let content = window.contentView else { return middle }
        let point = content.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let frame = area.frame(in: .global)
        let place = CGPoint(
            x: point.x - frame.minX, y: (content.isFlipped ? point.y : content.bounds.height - point.y) - frame.minY)
        return CGRect(origin: .zero, size: area.size).contains(place) ? place : middle
    }
}

/// The notice comes out of the button and goes back into it.
private struct NoticeEntrance: Transition {
    let still: Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        let away = !phase.isIdentity
        content
            .scaleEffect(away && !still ? 0.3 : 1, anchor: .leading)
            .offset(x: away && !still ? -Theme.margin : 0)
            .opacity(away ? 0 : 1)
    }
}
