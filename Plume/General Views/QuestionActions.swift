import SwiftUI

/// Keeps the safe answer first when long labels or larger text need another line.
struct QuestionActions<Content: View>: View {
    /// The gap between buttons, or the platform default.
    var spacing: CGFloat?
    /// The actions in reading order, beginning with the option that grants nothing.
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
            HStack(spacing: spacing) { content }
        #else
            Answers(spacing: spacing ?? Theme.space) { content }
        #endif
    }
}

#if os(iOS)
    // Keep the same buttons and accessibility focus when Dynamic Type changes the arrangement.
    private struct Answers: Layout {
        let spacing: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let row = subviews.map { $0.sizeThatFits(.unspecified) }
            let gaps = CGFloat(max(0, row.count - 1)) * spacing
            let width = row.reduce(gaps) { $0 + $1.width }
            guard let limit = proposal.width, width > limit else {
                return CGSize(width: width, height: row.map(\.height).max() ?? 0)
            }
            let column = ProposedViewSize(width: limit, height: nil)
            return CGSize(width: limit, height: subviews.reduce(gaps) { $0 + $1.sizeThatFits(column).height })
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let row = sizeThatFits(proposal: .unspecified, subviews: subviews, cache: &cache)
            let stacked = row.width > bounds.width
            let size = ProposedViewSize(width: stacked ? bounds.width : nil, height: nil)
            var origin = bounds.origin
            for view in subviews {
                let extent = view.sizeThatFits(size)
                if !stacked { origin.y = bounds.midY - extent.height / 2 }
                view.place(at: origin, proposal: size)
                if stacked { origin.y += extent.height + spacing } else { origin.x += extent.width + spacing }
            }
        }
    }
#endif

#if DEBUG
    #Preview {
        QuestionActions {
            Button("Cancel") {}
            Button("Allow Once") {}
        }
        .buttonStyle(.glass)
        .controlSize(Theme.answerControl)
        .frame(width: Theme.question)
    }
#endif
