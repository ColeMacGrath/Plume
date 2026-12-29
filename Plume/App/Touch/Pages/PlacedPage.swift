import SwiftUI

/// One page in its place, with everything that can move it.
struct PlacedPage: View {
    /// The tab.
    let tab: TouchTab
    /// The window.
    let stage: Stage

    var body: some View {
        let browser = stage.browser, isCurrent = tab === browser.tab
        let isPartner = !isCurrent && browser.pair?.contains(tab) == true, isFull = stage.place == .full
        let pane = stage.pane(of: tab), reveal = stage.reveal, center = stage.revealCenter
        let opensAsCircle = (isCurrent || isPartner) && reveal?.opens(tab) == true
        let isVisible = isCurrent ? !stage.isPageParked : isPartner || isUnder || isNext
        TabPage(tab: tab, stage: stage, isCurrent: isCurrent)
            .frame(width: pane.width, height: pane.height)
            .overlay {
                if browser.space.isPrivate {
                    // The mask covers the page while it shrinks into its card, before the card takes over.
                    PrivateCover(space: browser.space, scale: stage.pageRect.width / max(pane.width, 1))
                        .opacity(isCurrent && stage.place == .card ? 1 : 0)
                        .allowsHitTesting(false)
                }
            }
            .overlay { SplitFrame(stage: stage, isCurrent: isCurrent) }
            .clipShape(
                CircleShape(
                    radius: opensAsCircle ? stage.revealRadius : CircleShape.open,
                    center: CGPoint(x: center.x - pane.minX, y: center.y - pane.minY))
            )
            .modifier(PagePlace(stage: stage, pane: pane, isCurrent: isCurrent))
            .modifier(SlideOffset(stage: stage, isMoving: isNext || isInUse, start: isNext ? slideStart : 0))
            // The opening circle shows the change, so a page is there at once or not at all.
            .animation(nil) { $0.opacity(isVisible ? 1 : 0) }
            .opacity(isPartner && !isFull ? 0 : isClosing ? 0.35 : 1)
            .zIndex(isCurrent || isPartner ? 2 : isUnder ? 1 : 0)
            .allowsHitTesting((isCurrent || isPartner) && isFull && stage.card == nil && !stage.isStripOpen)
            .accessibilityHidden(!(isCurrent || isPartner) || stage.isGridShown || stage.card != nil)
    }

    private var isInUse: Bool { stage.browser.group(of: stage.browser.tab).contains { $0 === tab } }

    /// Comes in with the swipe.
    private var isNext: Bool {
        guard !isInUse, let target = stage.slideTarget else { return false }
        return stage.browser.group(of: target).contains { $0 === tab }
    }

    private var slideStart: CGFloat { (stage.slideDirection < 0 ? 1 : -1) * (stage.pageArea.width + Stage.pageGap) }

    /// Still there behind the page that opens or grows.
    private var isUnder: Bool {
        if stage.leaving?.tab === tab { return true }
        guard let old = stage.reveal?.oldTab else { return false }
        return stage.browser.group(of: old).contains { $0 === tab }
    }

    /// Letting go of the divider now would close this half.
    private var isClosing: Bool { stage.closingPane != nil && stage.browser.pair?.side(of: tab) == stage.closingPane }
}

#if DEBUG
    #Preview {
        TouchPreview(sites: []) { PlacedPage(tab: $0.browser.tab, stage: $0) }
    }
#endif
