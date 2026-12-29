#if DEBUG
    import SwiftUI

    /// Shows one part of the touch interface in a window of its own, with example tabs that are never saved.
    ///
    /// The tabs only have addresses. A preview that draws a page uses an empty tab or a fake page, so nothing is loaded.
    struct TouchPreview<Content: View>: View {
        /// The sites of the example tabs, in this order.
        ///
        /// The last one is in front.
        var sites = ["birds.example", "nests.example"]
        /// How many more sites are pinned, without a tab.
        var pins = 0
        /// Whether the window shows private browsing.
        var isPrivate = false
        /// Sets the state that the part needs, such as an open card.
        var prepare: (Stage) -> Void = { _ in }
        /// The part itself.
        @ViewBuilder let content: (Stage) -> Content
        @State private var stage = Stage(TouchBrowser(WindowSessions()), settings: SettingsModel())
        @State private var isReady = false

        var body: some View {
            GeometryReader { outer in
                ZStack {
                    if isReady { content(stage) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .coordinateSpace(.named(StageView.space))
                .onAppear { stage.window = BarGeometry(window: outer) }
            }
            .task { await open() }
        }

        private func open() async {
            let browser = stage.browser
            _ = await browser.open(nil, last: nil)
            for number in 0..<pins {
                guard let address = AddressInput.destination("pin\(number).example"),
                    let id = browser.tabs.openTab(address, selecting: false)
                else { break }
                browser.tabs.togglePin(id)
                browser.tabs.close(id)
            }
            for site in sites { if let address = AddressInput.destination(site) { browser.addTab(address) } }
            if isPrivate, let last = browser.spaces.last { browser.select(last.id) }
            prepare(stage)
            isReady = true
        }
    }
#endif
