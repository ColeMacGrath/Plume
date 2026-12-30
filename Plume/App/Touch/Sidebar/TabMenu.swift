import SwiftUI

/// The actions of a tab in the sidebar.
struct TabMenu: View {
    /// The tab.
    let tab: TouchTab
    /// The window.
    let stage: Stage

    var body: some View {
        if stage.browser.pair?.contains(tab) == true {
            Button("Leave split view", systemImage: "rectangle") {
                if tab.isBlank { stage.leaveSplit() } else { stage.endSplit(keeping: tab) }
            }
        } else if tab !== stage.browser.tab {
            Button(
                "Add to split view",
                systemImage: stage.panes().isStacked ? "rectangle.split.1x2" : "rectangle.split.2x1"
            ) { stage.split(with: tab) }
        }
        if let call = tab.model.call(in: tab.id) {
            if call.hidesCall { Button("Show call controls", systemImage: "eye") { call.hidesCall = false } }
            Button("End call", systemImage: "phone.down.fill") { call.endCall() }
        }
        let isPinned = tab.isPinnedHere
        Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") { stage.togglePin(tab) }
            .disabled(!tab.canPin)
        // A closed pin has no page to close.
        if tab.record?.state != .closed {
            Button("Close tab", systemImage: "xmark", role: .destructive) {
                stage.closeTab(tab, from: CGPoint(x: stage.pageArea.minX, y: 260))
            }
        }
        if stage.browser.list.count > 1 {
            Button("Close all tabs", systemImage: "xmark.square", role: .destructive) { stage.isClosingAll = true }
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { stage in
            Menu(stage.browser.tab.title) { TabMenu(tab: stage.browser.tab, stage: stage) }
        }
    }
#endif
