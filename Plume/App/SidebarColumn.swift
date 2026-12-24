import SwiftUI

/// Gives the page the room beside the sidebar and follows a dragged edge.
///
/// Reading the width here keeps a drag away from the rest of the window.
struct SidebarColumn: ViewModifier {
    /// The size on screen, or hidden while a video covers the window.
    let size: SidebarSize
    /// The full sidebar’s width.
    let width: SidebarWidth

    func body(content: Content) -> some View {
        let column = size.column(full: width.live)
        content.modifier(SidebarViewport(width: column, target: column))
    }
}

/// Sizes the sidebar’s one glass surface, so a change of size reads as the same panel growing or shrinking.
struct SidebarFrame: ViewModifier {
    /// Whether the surface holds the address and the names.
    let expanded: Bool
    /// The full sidebar’s width.
    let width: SidebarWidth

    func body(content: Content) -> some View {
        content
            .frame(width: expanded ? width.live : Theme.rail, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Lets one layout leave before the next arrives, because names and icons in different places can’t blend.
struct SidebarSwap: Transition {
    /// Whether to change at once.
    let still: Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .animation(
                still
                    ? nil
                    : .smooth(duration: Theme.questionFade).delay(phase == .didDisappear ? 0 : Theme.questionFade),
                value: phase)
    }
}

/// Lays out the full sidebar at its own width while the glass around it is still changing.
struct SidebarContentWidth: ViewModifier {
    /// The full sidebar’s width.
    let width: SidebarWidth

    func body(content: Content) -> some View { content.frame(width: width.live) }
}
