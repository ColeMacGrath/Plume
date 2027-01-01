import SwiftUI

/// The middle button: the site, its loading, short messages, and every card it grows into.
struct MainDrop: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let frame = stage.frame(.main), isCard = stage.card != nil, label = stage.label
        GlassDrop(frame: frame, tint: isCard ? stage.readableTint(scheme) : stage.glassTint(scheme)) {
            ZStack {
                MainLabel(label: label, isPill: stage.isPill)
                    .opacity(isCard || stage.isPlus || !stage.browser.tabs.ready ? 0 : 1)
                    // Keep the address out of the moving grid without delaying the glass or its position.
                    .animation(stage.card == .more ? nil : Feel.addressReturn) {
                        $0.opacity(stage.card == .more ? 0 : 1)
                    }
                Image(systemName: "plus")
                    .font(.title2.weight(.medium))
                    .opacity(stage.isPlus ? 1 : 0)
            }
            .dynamicTypeSize(...BarView.largest)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .barTouch(.main, stage: stage)
            .allowsHitTesting(!isCard)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(stage.isPlus ? String(localized: "New tab") : label.text)
            // The open lock says it only to the eye.
            .accessibilityValue(label.isSite && stage.browser.tab.isInsecure ? Text("Not secure") : Text(verbatim: ""))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { stage.tap(.main) }
            .accessibilityActions { MainActions(stage: stage) }
            .accessibilityHidden(isCard)
            .overlay {
                ZStack {
                    if let card = stage.card {
                        CardView(card: card, stage: stage)
                            .transition(.opacity.combined(with: .scale(0.92)))
                    }
                }
                // A card that fades out still lies over the button. The next touch belongs to the button.
                .allowsHitTesting(isCard)
            }
            .clipShape(.rect(cornerRadius: min(frame.corner, min(frame.size.width, frame.size.height) / 2)))
        }
        .overlay {
            LoadingRim(stage: stage, isHidden: isCard || stage.isPlus)
                .frame(width: frame.size.width, height: frame.size.height)
                .position(frame.center)
                .allowsHitTesting(false)
        }
        .background {
            // Measures the words, so the glass can take their width.
            Text(label.text)
                .font(.subheadline.weight(.semibold))
                .fixedSize()
                .dynamicTypeSize(...BarView.largest)
                .hidden()
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { width in
                    stage.animate(Feel.drop) { stage.labelWidth = width }
                }
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { MainDrop(stage: $0) }
    }
#endif
