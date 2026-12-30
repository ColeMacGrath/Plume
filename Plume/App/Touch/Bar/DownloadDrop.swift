import QuickLook
import SwiftUI

/// A button of its own for a file on its way, so the address stays free.
///
/// The file flies there from the finger. The button names it for a moment, then shows only a ring. It opens once more
/// when the file is saved, or when it isn’t, and leaves.
struct DownloadDrop: View {
    /// The window.
    let stage: Stage
    @Environment(\.appearsActive) private var active
    @State private var ticket = DownloadTicket()
    @State private var flights: [DownloadFlight.Path] = []
    /// When the page’s question left the screen, so its answer is where the file begins.
    @State private var answered: ContinuousClock.Instant?
    @State private var preview: URL?
    @State private var shared: SharedFile?
    @State private var isMissing = false

    private struct SharedFile: Identifiable {
        let id = UUID()
        let url: URL
    }

    var body: some View {
        let model = stage.downloads, place = stage.downloadPlace, isCovered = stage.coversDownload
        let isComing = model.items.contains { [.running, .restarting, .checking].contains($0.phase) }
        ZStack {
            if !isCovered, isComing || ticket.isOpen || !flights.isEmpty {
                DownloadPill(model: model, ticket: ticket, stage: stage, isMissing: isMissing, action: tap)
                    .transition(OpacityTransition().combined(with: ScaleTransition(stage.reduceMotion ? 1 : 0.5)))
            }
            ForEach(flights) { path in
                DownloadFlight(path: path, end: place.middle, lift: Feel.flightLift) {
                    flights.removeAll { $0.id == path.id }
                    ticket.land()
                }
            }
        }
        .animation(stage.reduceMotion ? Feel.calm : Feel.drop, value: ticket.isOpen)
        .animation(stage.reduceMotion ? Feel.calm : Feel.drop, value: isComing)
        .animation(stage.reduceMotion ? Feel.calm : Feel.drop, value: isCovered)
        .animation(stage.reduceMotion ? Feel.calm : Feel.drop, value: place)
        .sensoryFeedback(.impact(weight: .light), trigger: ticket.landings)
        .sensoryFeedback(trigger: ticket.state) { _, state in
            switch state {
            case .saved: .success
            case .failed: .error
            default: nil
            }
        }
        .onChange(of: isCovered, initial: true) {
            // What someone types or chooses comes first. The news waits.
            ticket.isHeld = isCovered
            follow()
        }
        .onChange(of: stage.card) { old, _ in if old == .question { answered = .now } }
        .onChange(of: model.news.count, initial: true) { follow() }
        .onChange(of: active) { follow() }
        .onChange(of: ticket.isOpen) { if ticket.isOpen { isMissing = false } }
        .onChange(of: ObjectIdentifier(model)) {
            // Another space has its own downloads.
            flights = []
            ticket.close()
        }
        .quickLookPreview($preview)
        .sheet(item: $shared) { ShareSheet(url: $0.url).presentationDetents([.medium, .large]) }
        #if DEBUG
            .modifier(FakeDownloadArrival(model: model, cue: stage.browser.tab.title))
        #endif
    }

    /// Takes what happened since the last look, if this is the window in use and nothing covers the button.
    private func follow() {
        guard active, !stage.coversDownload else { return }
        let news = stage.downloads.takeNews(), new = news.filter { !$0.ended }.map(\.item)
        if !new.isEmpty {
            ticket.begin(new)
            if stage.reduceMotion {
                ticket.land()
            } else {
                let start = origin
                flights += (0..<min(new.count, Theme.flights)).map {
                    DownloadFlight.Path(start: start, delay: Double($0) * Theme.flightGap)
                }
            }
        }
        for item in news where item.ended { ticket.end(item.item) }
    }

    /// The answer to a question, the link under the finger, or the middle of the page.
    private var origin: CGPoint {
        if let answered, answered.duration(to: .now) < .seconds(1) {
            return stage.isMac ? CGPoint(x: stage.pageArea.midX, y: stage.pageArea.midY) : stage.frame(.main).center
        }
        return stage.lastTap == .zero ? CGPoint(x: stage.pageArea.midX, y: stage.pageArea.midY) : stage.lastTap
    }

    /// Opens the saved file, tries a failed one again, or shows the list.
    private func tap() {
        guard ticket.isOpen, let state = ticket.state, state != .running else { return stage.sheet = .downloads }
        if state == .failed {
            guard let item = ticket.retryable else { return stage.sheet = .downloads }
            Task {
                await item.tryAgain()
                ticket.wait()
            }
        } else if ticket.items.count == 1, let file = ticket.items.first?.receipt {
            Task {
                do {
                    // Only a checked PDF opens here. Everything else goes where the person sends it.
                    if file.canPreview {
                        preview = try await file.verifiedPDF()
                    } else {
                        shared = SharedFile(url: try await file.verified())
                    }
                    ticket.close()
                } catch { isMissing = true }
            }
        } else {
            ticket.close()
            stage.sheet = .downloads
        }
    }
}

extension Stage {
    /// Where the button for a file on its way stands, and which way it opens.
    struct DownloadPlace: Equatable {
        /// The middle of the closed button.
        let middle: CGPoint
        /// Whether it opens toward the right.
        let opensRight: Bool
        /// The widest it may be in this window.
        let room: CGFloat
    }

    /// Above Tabs, or above the address where the round buttons stand on a side.
    var downloadPlace: DownloadPlace {
        let half = Feel.download / 2
        let calls = CGFloat(browser.tabs.calls.count { !$0.hidesCall && $0.secureSite != nil }) * (44 + 8)
        if isMac {
            let notice: CGFloat = browser.closed != nil || toast != nil ? 48 + 8 : 0
            return DownloadPlace(
                middle: CGPoint(
                    x: pageArea.minX + 16 + half,
                    y: window.size.height - max(window.insets.bottom, 16) - half - max(notice, calls)),
                opensRight: true, room: pageArea.width - 32)
        }
        let geometry = geometry, opensRight = geometry.rail == .leading
        let base = geometry.rail == nil ? geometry.rest(.tabs) : geometry.rest(.main)
        let x: CGFloat =
            switch geometry.rail {
            case .leading: geometry.leadingRoom + 14 + half
            case .trailing: geometry.size.width - geometry.trailingRoom - 14 - half
            case nil: base.center.x
            }
        var room = opensRight ? geometry.size.width - 14 - (x - half) : x + half - 14
        if let fold = geometry.fold, fold.height > fold.width {
            // It stays on its own side of a fold.
            if opensRight, fold.minX > x { room = min(room, fold.minX - 10 - (x - half)) }
            if !opensRight, fold.maxX < x { room = min(room, x + half - fold.maxX - 10) }
        }
        return DownloadPlace(
            middle: CGPoint(x: x, y: base.center.y - base.size.height / 2 - 12 - half - calls),
            opensRight: opensRight, room: room)
    }

    /// Whether something the person is using covers the place of the button.
    var coversDownload: Bool {
        card != nil || isStripOpen || isGridShown || keyboard > 0 || sheet != nil || privateLocked
    }
}

#if DEBUG
    #Preview {
        TouchPreview { DownloadDrop(stage: $0) }
    }
#endif
