import SwiftUI

/// Announces one new transfer in the active window, even with the sidebar folded away.
struct DownloadArrival: View {
    /// Resolves the sidebar button in the window's coordinates after it appears.
    nonisolated enum Target: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }

        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            if let anchor = nextValue() { value = anchor }
        }
    }

    /// The current ordinary space or private window's transfers.
    let model: DownloadsModel
    /// The visible button, absent while the sidebar is hidden.
    let target: Anchor<CGRect>?
    /// Replaces the flight with a stationary announcement for Reduce Motion.
    let still: Bool
    @Environment(\.appearsActive) private var active
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var event: ContinuousClock.Instant?
    @State private var landed = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let event, active, event == model.arrival {
                GeometryReader { area in
                    let rect = target.map { area[$0] }
                    let x = rect?.midX ?? Theme.outer
                    let y = rect?.midY ?? area.size.height - Theme.header
                    if !still {
                        Image(systemName: "arrow.down.doc.fill")
                            .font(Theme.heading)
                            .foregroundStyle(theme.accent)
                            .frame(width: Theme.header, height: Theme.header)
                            .background(solid ? theme.surface : .clear, in: Circle())
                            .glassEffect(solid ? .identity : .regular, in: .circle)
                            .shadow(color: theme.shadow, radius: Theme.gap)
                            .scaleEffect(landed ? 0.52 : 1)
                            .opacity(landed ? 0 : 1)
                            .animation(.easeIn(duration: Theme.fade).delay(Theme.slide), value: landed)
                            .position(x: x, y: y)
                            .offset(x: landed ? 0 : area.size.width * 0.55 - x)
                            .animation(.easeOut(duration: Theme.slide + Theme.fade), value: landed)
                            .offset(y: landed ? 0 : area.size.height * 0.42 - y)
                            .animation(
                                .timingCurve(0.35, -0.35, 0.6, 1, duration: Theme.slide + Theme.fade), value: landed
                            )
                            .id(event)
                            .accessibilityHidden(true)
                    }
                }
                Label("Download started", systemImage: "arrow.down.to.line")
                    .font(Theme.body.weight(.medium))
                    .foregroundStyle(theme.ink)
                    .padding(.vertical, Theme.inset)
                    .padding(.horizontal, Theme.indent)
                    .background(solid ? theme.surface : .clear, in: Capsule())
                    .glassEffect(solid ? .identity : .regular, in: .capsule)
                    .padding(.leading, Theme.margin)
                    .padding(.bottom, Theme.picker)
                    .transition(OpacityTransition())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .task(id: event) {
            guard let deadline = event else { return }
            if .now < deadline {
                AccessibilityNotification.Announcement(String(localized: "Download started")).post()
                do {
                    if !still {
                        try await Task.sleep(for: .milliseconds(50))
                        landed = true
                    }
                    try await Task.sleep(until: deadline, clock: .continuous)
                } catch { return }
            }
            guard !Task.isCancelled, event == deadline else { return }
            withAnimation(still ? nil : .easeOut(duration: Theme.fade)) { event = nil }
        }
        .onDisappear { event = nil }
        .onChange(of: active) { if !active { event = nil } }
        .onChange(of: model.arrival) {
            guard active, let next = model.arrival, model.consume(next) else { return }
            landed = false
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
