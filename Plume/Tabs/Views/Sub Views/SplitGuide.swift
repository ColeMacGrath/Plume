import SwiftUI

/// A window-local preview of the two sides, without resizing a document or copying page pixels.
struct SplitGuide: View {
    /// The window tracking this drag.
    let model: TabsModel
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let proposal = model.landing
        ZStack {
            if let proposal, !model.grouped {
                halves(proposal)
                    .transition(.opacity)
            }
        }
        .animation(still ? nil : .smooth(duration: Theme.fade), value: proposal != nil)
    }

    private func halves(_ proposal: SplitLanding) -> some View {
        GeometryReader { area in
            let size = area.size
            ZStack {
                if !solid { theme.shade }
                HStack(spacing: Theme.gap) {
                    guide(active: proposal.leading, width: size.width)
                    Spacer(minLength: 0)
                    guide(active: !proposal.leading, width: size.width)
                }
                .padding(Theme.space)
                .animation(still ? nil : .smooth(duration: Theme.fade), value: proposal.leading)
            }
        }
    }

    private func guide(active: Bool, width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius)
        let expanded = max(0, width / 2 - Theme.space - Theme.gap / 2)
        return
            shape
            .fill(solid || theme.increased ? theme.surface : theme.tint)
            .overlay { if active { shape.fill(theme.selected) } }
            .overlay {
                shape.strokeBorder(active ? theme.accent : theme.divider, lineWidth: active ? Theme.hair : Theme.rule)
            }
            .frame(width: active ? expanded : width * 0.19)
    }
}
