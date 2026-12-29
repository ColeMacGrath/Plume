import SwiftUI

/// One tab: its web page, the start page, or what Plume says instead.
struct TabPage: View {
    /// The tab.
    let tab: TouchTab
    /// The window.
    let stage: Stage
    /// Whether the bar talks about this tab.
    let isCurrent: Bool

    var body: some View {
        ZStack {
            Rectangle().fill(Theme.page)
            if let model = tab.browser {
                LivePage(tab: tab, model: model, stage: stage, isCurrent: isCurrent).id(ObjectIdentifier(model))
            } else if let file = tab.file {
                LocalPage(page: file, insets: stage.paneWindow(of: tab).pageInsets)
            } else if !tab.model.ready {
                // The saved tabs are still opening. The plain page color says less than a start page that vanishes again.
                EmptyView()
            } else if tab.isBlank {
                SpaceStartPage(stage: stage, tab: tab)
            } else {
                SleepingPage(tab: tab)
            }
        }
        .modifier(PageTouch(tab: tab, stage: stage))
    }
}

/// The finger on a page.
///
/// It follows along without taking anything from the page.
private struct PageTouch: ViewModifier {
    let tab: TouchTab
    let stage: Stage
    @GestureState private var isDown = false

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(StageView.space))
                    .updating($isDown) { _, isDown, _ in isDown = true }
                    .onChanged {
                        stage.focus(tab)
                        stage.pagePulled(start: $0.startLocation, to: $0.location)
                    }
                    .onEnded { _ in stage.pageReleased(cancelled: false) }
            )
            // On iPad the drag above stays silent for a plain tap, and a link opens from where it was tapped.
            .simultaneousGesture(
                SpatialEventGesture(coordinateSpace: .named(StageView.space)).onChanged { events in
                    guard let finger = events.first(where: { $0.phase == .active }) else { return }
                    stage.focus(tab)
                    stage.lastTap = finger.location
                    stage.tapped = .now
                }
            )
            .onChange(of: isDown) { _, isDown in
                if !isDown { stage.pageReleased(cancelled: true) }
            }
    }
}

#if DEBUG
    #Preview {
        TouchPreview(sites: []) { TabPage(tab: $0.browser.tab, stage: $0, isCurrent: true) }
    }
#endif
