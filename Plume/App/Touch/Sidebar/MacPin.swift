import SwiftUI

/// A pinned site in the sidebar.
struct MacPin: View {
    /// The tab.
    let tab: TouchTab
    /// The window.
    let stage: Stage

    var body: some View {
        let isCurrent = tab === stage.browser.tab, isClosed = tab.record?.state == .closed
        PlacedButton(stage: stage) {
            isClosed ? stage.openPin(tab.id, from: $0) : stage.show(tab, from: $0)
        } label: {
            if let record = tab.record {
                TabTile(
                    tab: record, badge: tab.badge, rail: false, selected: isCurrent, hovering: false, watching: false,
                    calling: tab.model.call(in: tab.id) != nil)
            }
        }
        .contentShape(.contextMenuPreview, .rect(cornerRadius: Theme.tileRadius))
        .contextMenu { TabMenu(tab: tab, stage: stage) }
        .modifier(SidebarLift(tab: tab, stage: stage))
        .accessibilityLabel(isClosed ? String(localized: "\(tab.title), Closed") : tab.title)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

#if DEBUG
    #Preview {
        TouchPreview { MacPin(tab: $0.browser.tab, stage: $0).frame(width: 60, height: 60) }
    }
#endif
