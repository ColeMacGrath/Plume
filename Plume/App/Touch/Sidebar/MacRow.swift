import SwiftUI

/// A tab in the sidebar.
struct MacRow: View {
    /// The tab.
    let tab: TouchTab
    /// The window.
    let stage: Stage

    var body: some View {
        let isCurrent = tab === stage.browser.tab,
            // The symbol shows a left and a right half, so it stays away when one page stands above the other.
            side = stage.panes().isStacked ? nil : stage.browser.pair?.side(of: tab).map { $0 == .first }
        HStack(spacing: 0) {
            PlacedButton(stage: stage) {
                stage.show(tab, from: $0)
            } label: {
                if let record = tab.record {
                    TabLabel(
                        tab: record, badge: tab.badge, caption: tab.title, selected: isCurrent, left: side,
                        watching: false, call: tab.model.call(in: tab.id)
                    )
                    .padding(.leading, Theme.inset)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
            }
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            if isCurrent {
                PlacedButton(stage: stage) {
                    stage.closeTab(tab, from: $0)
                } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Close \(tab.title)")
            }
        }
        .background(
            .primary.opacity(isCurrent ? 0.11 : stage.browser.pair?.contains(tab) == true ? 0.05 : 0),
            in: .rect(cornerRadius: 11)
        )
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 11))
        .contextMenu { TabMenu(tab: tab, stage: stage) }
        .modifier(SidebarLift(tab: tab, stage: stage))
    }
}

#if DEBUG
    #Preview {
        TouchPreview { MacRow(tab: $0.browser.tab, stage: $0).frame(width: 260) }
    }
#endif
