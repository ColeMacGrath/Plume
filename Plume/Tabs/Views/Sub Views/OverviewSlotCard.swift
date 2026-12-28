import SwiftUI

/// One card of the overview, with both pages of a split side by side.
struct OverviewSlotCard: View {
    /// The window owning the tabs.
    let tabs: TabsModel
    /// The tab or the split.
    let slot: OverviewSlot
    /// The position within this window.
    let index: Int
    /// Whether the keyboard cursor is here.
    let highlighted: Bool
    /// Whether letting go now would open the carried tab beside this one.
    let targeted: Bool
    /// Progress toward the compact card.
    let progress: CGFloat
    /// The visibility of a card that has a picture.
    let fade: CGFloat
    /// Opens one tab.
    let choose: (UUID) -> Void
    /// Separates the two pages of the split.
    let separate: () -> Void
    /// Opens this tab beside the one in use, for people who don’t drag.
    let join: () -> Void
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let split = slot.second != nil
        let shape = RoundedRectangle(cornerRadius: Theme.group * progress)
        HStack(spacing: split ? Theme.hair : 0) {
            ForEach(slot.tabs) { tab in
                TabPicture(tabs: tabs, tab: tab) { image in
                    OverviewCard(
                        tab: tab, index: index, picture: image,
                        badge: tabs.isPrivate ? nil : tabs.decoration(for: tab.id),
                        highlighted: highlighted, progress: progress
                    ) {
                        choose(tab.id)
                    }
                    .opacity(image != nil ? fade : min(fade, progress))
                }
                .accessibilityActions {
                    if split { Button("Ungroup", action: separate) }
                    if joins { Button("Add to split view", action: join) }
                }
            }
        }
        .overlay {
            if targeted {
                shape.fill(theme.accent.opacity(0.12))
                    .overlay { shape.strokeBorder(theme.accent, lineWidth: Theme.compact) }
                    .allowsHitTesting(false)
            }
        }
        .contextMenu {
            if split { Button("Ungroup", systemImage: "rectangle.on.rectangle.slash", action: separate) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(split ? Text("Split view") : Text(verbatim: ""))
    }

    private var joins: Bool {
        tabs.session.selection.map { tabs.canPair(slot.id, with: $0) } ?? false
    }
}
