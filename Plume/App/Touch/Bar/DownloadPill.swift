import SwiftUI

/// The glass of a file on its way: a ring, or the ring with the name of the file.
struct DownloadPill: View {
    /// The transfers of the space on screen.
    let model: DownloadsModel
    /// What it says.
    let ticket: DownloadTicket
    /// The window.
    let stage: Stage
    /// Whether the saved file is gone.
    let isMissing: Bool
    /// What a tap does.
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.plumeTheme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .subheadline) private var tall = Feel.downloadTall
    @ScaledMetric(relativeTo: .subheadline) private var wide = Feel.downloadOpen

    var body: some View {
        let place = stage.downloadPlace, isOpen = ticket.isOpen, side = Feel.download
        // Larger text gets a larger button, as far as the window allows.
        let room = min(wide, place.room)
        let size = isOpen ? CGSize(width: room, height: tall) : CGSize(width: side, height: side)
        let shape = RoundedRectangle(cornerRadius: min(size.height / 2, Feel.downloadTall / 2))
        let edge = Alignment(horizontal: place.opensRight ? .leading : .trailing, vertical: .center)
        Button(action: action) {
            ZStack(alignment: edge) {
                if isOpen {
                    words
                        .padding(place.opensRight ? .leading : .trailing, side + 4)
                        .padding(place.opensRight ? .trailing : .leading, 18)
                        .frame(width: room, alignment: .leading)
                        .transition(.opacity)
                }
                picture.frame(width: side, height: side).padding(.horizontal, isOpen ? 4 : 0)
            }
            .frame(width: size.width, height: size.height, alignment: edge)
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(stage.readableTint(scheme)).interactive(), in: shape)
        .modifier(LandingBump(landings: ticket.landings, strength: 0.3))
        // The corner beside Tabs stays where it is, and the button opens away from it.
        .position(
            x: place.middle.x + (size.width - side) / 2 * (place.opensRight ? 1 : -1),
            y: place.middle.y - (size.height - side) / 2
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Downloads")
        .modifier(SpokenProgress(model: model, words: isOpen ? Text("\(title), \(detail)") : nil))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, action)
        .accessibilityIdentifier("downloadDrop")
    }

    /// The ring or the result, which change places at once.
    ///
    /// Otherwise the old one would cross the words while the button opens.
    private var picture: some View {
        Group {
            switch ticket.isOpen ? ticket.state : .running {
            case .saved: Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(theme.accent)
            case .failed: Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(theme.hangUp)
            default: DownloadRing(model: model, side: Feel.downloadRing, line: 2.5).font(.footnote.weight(.bold))
            }
        }
        .transition(.identity)
        .dynamicTypeSize(...BarView.largest)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            title.font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
            detail.font(.footnote).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? 2 : 1)
        }
    }

    private var title: Text {
        guard ticket.items.count == 1, let item = ticket.items.first else {
            return Text("\(ticket.items.count) files")
        }
        return item.name.map { Text(verbatim: $0) } ?? Text("Download started")
    }

    private var detail: Text {
        if isMissing { return Text("File missing or no longer verified.") }
        switch ticket.state {
        case .saved: return ticket.items.count == 1 ? Text("Saved. Tap to open") : Text("Saved. Tap to see them")
        case .failed:
            return ticket.retryable == nil ? Text("The download stopped. Not saved.") : Text("Failed. Tap to retry")
        default: return Text(verbatim: ticket.items.first?.site ?? "")
        }
    }
}

/// Tells VoiceOver what the button shows, apart from the glass so progress never redraws that.
private struct SpokenProgress: ViewModifier {
    let model: DownloadsModel
    let words: Text?

    func body(content: Content) -> some View {
        content.accessibilityValue(
            words ?? Text(model.progress ?? 0, format: .percent.precision(.fractionLength(0))))
    }
}
