import SwiftUI

/// A sidebar target whose ring follows the active transfers without a separate timer.
struct DownloadButton: View {
    /// The active window’s download list.
    let model: DownloadsModel
    /// Opens a private sheet instead of the shared ordinary window when provided.
    var present: (() -> Void)?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.plumeTheme) private var theme
    @State private var arrival: UUID?
    @State private var flying = false
    @State private var bounced: UUID?
    @State private var showing = false

    var body: some View {
        Group {
            if model.hasEntries { control }
        }
        #if DEBUG
            .task {
                if CommandLine.arguments.contains("-preview-transfers") { openWindow(id: "downloads") }
                if CommandLine.arguments.contains("-preview-arrival"),
                    let address = AddressInput.destination("birds.example")
                {
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    let transfer = FakeFileTransfer(source: address)
                    transfer.value = 0.72
                    model.receive(transfer)
                    try? await Task.sleep(for: .seconds(1))
                    transfer.observer?.failed(resume: nil)
                }
            }
        #endif
        .task(id: arrival) {
            guard let event = arrival, !still, active else { return }
            withAnimation(.timingCurve(0.35, 0.04, 0.7, 1, duration: Theme.slide)) { flying = true }
            do { try await Task.sleep(for: .milliseconds(280)) } catch {
                flying = false
                return
            }
            withAnimation(.easeOut(duration: Theme.questionFade)) { flying = false }
            if !still && active { bounced = event }
        }
        .onChange(of: model.items.first(where: { $0.phase == .review })?.id) { _, pending in
            if active && pending != nil { showing = true }
        }
        .onChange(of: model.arrival) {
            guard let event = model.arrival, active, model.consume(event), !still else { return }
            arrival = event
        }
    }

    private var control: some View {
        let width = Theme.header
        let height = Theme.picker
        let running = model.items.filter { $0.phase == .running }
        let progress = running.reduce(0.0) { $0 + ($1.progress ?? 0) } / Double(max(1, running.count))
        return Button {
            showing.toggle()
        } label: {
            ZStack {
                Image(systemName: "arrow.down.to.line")
                    .symbolEffect(.bounce.down, options: .nonRepeating, value: bounced)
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
        .overlay {
            if flying && !still && active {
                Image(systemName: "doc.fill")
                    .font(Theme.heading).foregroundStyle(theme.accent)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .transition(
                        AsymmetricTransition(
                            insertion: OffsetTransition(CGSize(width: -width, height: -height)).combined(
                                with: OpacityTransition()),
                            removal: OpacityTransition()))
            }
        }
    }
}

#if DEBUG
    #Preview { DownloadButton(model: DownloadsModel()) }
#endif
