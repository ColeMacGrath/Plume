import SwiftUI

/// The pages of a shelf with more sites than fit, below its glass.
///
/// A tap on the leading or trailing half turns the page, as with the system’s own dots.
struct ShelfDots: View {
    /// The page on screen, counted from zero.
    let page: Int
    /// How many pages there are.
    let pages: Int
    /// Turns the page by one step.
    let turn: (Int) -> Void

    /// More dots than this are harder to count than a number is to read.
    private static let most = 9

    var body: some View {
        HStack(spacing: 0) {
            half(step: -1)
            half(step: 1)
        }
        .overlay {
            Group {
                if pages > Self.most {
                    Text("\(page + 1) of \(pages)").font(.footnote.weight(.semibold)).monospacedDigit()
                        .contentTransition(.numericText())
                } else {
                    HStack(spacing: 9) {
                        ForEach(0..<pages, id: \.self) { index in
                            Circle().fill(.primary.opacity(index == page ? 0.85 : 0.3)).frame(width: 7, height: 7)
                        }
                    }
                }
            }
            .allowsHitTesting(false)
        }
        .frame(width: 180, height: TouchShelfLayout.dots)
        .accessibilityElement()
        .accessibilityLabel("Pages of pinned sites")
        .accessibilityValue("\(page + 1) of \(pages)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: turn(1)
            case .decrement: turn(-1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("shelfPages")
    }

    private func half(step: Int) -> some View {
        Button {
            turn(step)
        } label: {
            Color.clear.contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

#if DEBUG
    #Preview("Shelf pages") {
        @Previewable @State var page = 1
        VStack {
            ShelfDots(page: page, pages: 4) { page = min(max(page + $0, 0), 3) }
            ShelfDots(page: 2, pages: 42) { _ in }
        }
    }
#endif
