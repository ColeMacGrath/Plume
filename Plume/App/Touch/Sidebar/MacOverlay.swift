import SwiftUI

/// What floats over the page in the Mac style: the command bar, questions, short notices and the button for a hidden sidebar.
struct MacOverlay: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let area = stage.pageArea, controls = stage.windowControls
        ZStack {
            if !stage.isSidebarShown {
                Button {
                    stage.animate(Feel.page) { stage.isSidebarShown = true }
                } label: {
                    Image(systemName: "sidebar.left").font(.body.weight(.medium)).frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(stage.glassTint(scheme)).interactive(), in: .circle)
                .accessibilityLabel("Show sidebar")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                // Beside those buttons and on their line, where the sidebar has its own row.
                .padding(.leading, controls.width > 0 ? controls.width + 10 : 12)
                .padding(.top, stage.sidebarButtonTop)
                .transition(.opacity)
            }
            notice
                .padding(16)
                .padding(.bottom, max(stage.window.insets.bottom - 6, 0))
                .frame(width: area.width, height: area.height, alignment: .bottomLeading)
                .position(x: area.midX, y: area.midY)
            ZStack {
                if let card = stage.card {
                    GlassDrop(frame: stage.macFrame(of: card), tint: stage.readableTint(scheme)) {
                        CardView(card: card, stage: stage)
                    }
                    .id(card)
                    .transition(.opacity.combined(with: .scale(0.96, anchor: anchor(of: card))))
                }
            }
            // A card that fades out still lies over the page. The next touch belongs to the page.
            .allowsHitTesting(stage.card != nil)
        }
    }

    private func anchor(of card: StageCard) -> UnitPoint {
        switch card {
        case .search: .top
        case .pin: .bottom
        default: .topLeading
        }
    }

    @ViewBuilder private var notice: some View {
        if stage.browser.closed != nil {
            Button {
                stage.undoClose(from: CGPoint(x: stage.pageArea.minX + 80, y: stage.window.size.height - 50))
            } label: {
                Label("Undo close", systemImage: "arrow.uturn.backward").modifier(NoticeText())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(stage.readableTint(scheme)).interactive(), in: .capsule)
            .transition(.opacity)
        } else if let toast = stage.toast {
            Button {
                if let sheet = stage.toastSheet { stage.toast = nil; stage.sheet = sheet }
            } label: {
                Text(toast).modifier(NoticeText())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(stage.toastSheet != nil)
            .glassEffect(.regular.tint(stage.readableTint(scheme)), in: .capsule)
            .transition(.opacity)
        }
    }
}

private struct NoticeText: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.subheadline.weight(.semibold)).padding(.horizontal, 18).frame(minHeight: 48).contentShape(
            .capsule)
    }
}
