import SwiftUI

/// Shows where a dragged site would open: left and right, or top and bottom, as the device places two pages now.
struct SplitGuides: View {
    /// The window.
    let stage: Stage
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let guide = stage.splitGuide, area = stage.pageArea
        ZStack(alignment: .topLeading) {
            if let guide {
                // Only the chosen half shows once there is one. The rest belongs to the page that stays.
                ForEach(guide.chosen.map { [$0] } ?? guide.sides, id: \.self) { side in
                    half(side, isChosen: guide.chosen == side)
                }
            }
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
        .position(x: area.midX, y: area.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func half(_ side: PaneSide, isChosen: Bool) -> some View {
        let panes = stage.panes(share: stage.browser.pair?.share ?? 0.5), color = stage.browser.space.color
        let frame = (isChosen ? panes[side] : strip(side, of: panes)).insetBy(dx: 8, dy: 8)
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return
            shape
            .fill(solid ? AnyShapeStyle(.background) : AnyShapeStyle(color.opacity(isChosen ? 0.22 : 0.1)))
            .overlay { shape.strokeBorder(color.opacity(isChosen ? 1 : 0.5), lineWidth: isChosen ? 2.5 : 1.5) }
            .overlay {
                Image(systemName: symbol(side, isStacked: panes.isStacked))
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(color)
                    .opacity(isChosen ? 0 : 1)
            }
            .frame(width: max(frame.width, 0), height: max(frame.height, 0))
            .offset(x: frame.minX, y: frame.minY)
            .transition(.opacity)
    }

    /// The outer edge of a half, before a site reaches it.
    private func strip(_ side: PaneSide, of panes: PaneGeometry) -> CGRect {
        let pane = panes[side], size = stage.pageArea.size
        if panes.isStacked {
            // Clear of the status bar and of the touch bar.
            let top = stage.window.insets.top, room = max(size.height * Feel.splitEdge, top + 60)
            return side == .first
                ? CGRect(x: 0, y: top, width: size.width, height: room - top)
                : CGRect(x: 0, y: size.height - room, width: size.width, height: room)
        }
        let width = size.width * Feel.splitEdge
        return CGRect(x: side == .first ? 0 : size.width - width, y: pane.minY, width: width, height: pane.height)
    }

    private func symbol(_ side: PaneSide, isStacked: Bool) -> String {
        switch (isStacked, side) {
        case (true, .first): "rectangle.tophalf.filled"
        case (true, .second): "rectangle.bottomhalf.filled"
        case (false, .first): "rectangle.lefthalf.filled"
        case (false, .second): "rectangle.righthalf.filled"
        }
    }
}
