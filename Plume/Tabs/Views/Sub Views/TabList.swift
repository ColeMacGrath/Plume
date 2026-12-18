import SwiftUI

/// The independently scrolling destinations in one space.
struct TabList: View {
    /// The available destinations and their ordering.
    let model: TabsModel
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let session = model.session
        let boundary = model.pinCount
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(session.tabs.prefix(boundary).enumerated(), id: \.element.id) { index, tab in
                        TabRow(
                            model: model, original: tab, badge: model.decoration(for: tab.id),
                            offset: index)
                    }
                    Rectangle().fill(theme.divider)
                        .frame(height: Theme.rule)
                        .padding(.vertical, Theme.inset)
                        .accessibilityHidden(true)
                    ForEach(session.tabs.dropFirst(boundary).enumerated(), id: \.element.id) { index, tab in
                        TabRow(
                            model: model, original: tab, badge: model.decoration(for: tab.id),
                            offset: index + boundary)
                    }
                }
                .animation(still ? nil : .easeOut(duration: Theme.fade), value: session.tabs.count)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Tabs")
            }
            .onChange(of: session.selection, initial: true) {
                if let selected = session.selection { proxy.scrollTo(selected) }
            }
            .onChange(of: model.selected?.pinned) {
                if let selected = session.selection { proxy.scrollTo(selected) }
            }
        }
    }
}

#if DEBUG
    #Preview { TabList(model: TabsModel.preview()) }
    #Preview("Long address") { TabList(model: TabsModel.preview(long: true)) }
#endif
