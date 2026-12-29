import SwiftUI

/// The button with the number of tabs.
struct TabsDrop: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let isVisible = stage.isVisible(.tabs), isDone = stage.isGridOpen && stage.mode != .lift,
            count = stage.browser.list.count
        GlassDrop(frame: stage.frame(.tabs), tint: stage.tint(.tabs, in: scheme)) {
            ZStack {
                Image(systemName: "checkmark")
                    .font(.title3.weight(.semibold))
                    .opacity(isDone ? 1 : 0)
                Text(count, format: .number)
                    .font(.footnote.weight(.bold).monospacedDigit())
                    .contentTransition(.numericText())
                    .frame(width: 23, height: 23)
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(lineWidth: 2) }
                    .opacity(isDone ? 0 : 1)
            }
            .opacity(isVisible ? 1 : 0)
            .barTouch(.tabs, stage: stage)
        }
        .allowsHitTesting(isVisible)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isDone ? "Done" : "Tabs")
        .accessibilityValue(Text(count, format: .number))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { stage.tap(.tabs) }
        .accessibilityActions {
            if stage.browser.list.count > 1 { Button("Close all tabs") { stage.isClosingAll = true } }
        }
        .accessibilityHidden(!isVisible)
    }
}

#if DEBUG
    #Preview {
        TouchPreview { TabsDrop(stage: $0) }
    }
#endif
