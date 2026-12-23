import SwiftUI

/// Announces one new transfer in the active window, even with the sidebar folded away.
struct DownloadArrival: View {
    /// The current ordinary space or private window's transfers.
    let model: DownloadsModel
    @Environment(\.appearsActive) private var active
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var event: ContinuousClock.Instant?

    var body: some View {
        let solid = opaque || theme.increased
        ZStack(alignment: .bottomLeading) {
            if let event, active, event == model.arrival {
                Label("Download started", systemImage: "arrow.down.to.line")
                    .font(Theme.body.weight(.medium))
                    .foregroundStyle(theme.ink)
                    .padding(.vertical, Theme.inset)
                    .padding(.horizontal, Theme.indent)
                    .background(solid ? theme.surface : .clear, in: Capsule())
                    .glassEffect(solid ? .identity : .regular.tint(theme.tint), in: .capsule)
                    .padding(.leading, Theme.margin)
                    .padding(.bottom, Theme.picker)
                    .transition(IdentityTransition())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .task(id: event) {
            guard let deadline = event else { return }
            if .now < deadline {
                AccessibilityNotification.Announcement(String(localized: "Download started")).post()
                do {
                    try await Task.sleep(until: deadline, clock: .continuous)
                } catch { return }
            }
            guard !Task.isCancelled, event == deadline else { return }
            event = nil
        }
        .onDisappear { event = nil }
        .onChange(of: active) { if !active { event = nil } }
        .onChange(of: model.arrival) {
            guard active, let next = model.arrival, model.consume(next) else { return }
            event = next
        }
        #if DEBUG
            .task {
                guard CommandLine.arguments.contains("-preview-arrival"),
                    let address = AddressInput.destination("birds.example")
                else { return }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                let transfer = FakeFileTransfer(source: address)
                transfer.value = 0.72
                transfer.sampleIncrement = 125_000
                model.receive(transfer)
            }
        #endif
    }
}
