import SwiftUI

/// A short row of cards from a single window, centered on the current choice.
struct RecentSwitcher: View {
    /// Live identities and saved pictures, never restored by a highlight.
    let tabs: TabsModel
    /// The order recorded at the start of the gesture.
    let cycle: RecentCycle
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        GeometryReader { proxy in
            let count = min(cycle.items.count, max(1, min(5, Int(proxy.size.width / 185))))
            let start = max(0, min(cycle.index - count / 2, cycle.items.count - count))
            let visible = cycle.items[start..<(start + count)]
            let opaque = solid || theme.increased
            let shape = RoundedRectangle(cornerRadius: Theme.cardRadius)
            ZStack {
                theme.shade.contentShape(Rectangle()).onTapGesture { cycle.cancel() }.accessibilityHidden(true)
                VStack(spacing: Theme.space) {
                    HStack(spacing: Theme.inset) {
                        ForEach(visible) { tab in
                            let i = visible.firstIndex(where: { $0.id == tab.id }) ?? start
                            TabPicture(tabs: tabs, tab: tab) { image in
                                OverviewCard(
                                    tab: tab, index: i, picture: image,
                                    badge: tabs.isPrivate ? nil : tabs.decoration(for: tab.id),
                                    highlighted: cycle.index == i, progress: 1
                                ) {
                                    cycle.finish(tabs, choosing: tab.id)
                                }
                            }
                            .frame(width: 158, height: 122)
                        }
                    }
                    Text("Recent tabs · \(cycle.index + 1) of \(cycle.items.count)")
                        .font(.callout).foregroundStyle(theme.ink)
                }
                .padding(Theme.space)
                .background(opaque ? theme.surface : theme.command, in: shape)
                .glassEffect(opaque ? .identity : .regular, in: shape)
                .shadow(color: theme.shadow, radius: Theme.outer, y: Theme.inset)
                .accessibilityIdentifier("recentTabs")
            }
        }
    }
}
