import SwiftUI

/// The owner of the browser in one window.
struct MainWindow: View {
    @State private var browser: BrowserModel

    /// Creates a window with its own browser or a supplied preview.
    ///
    /// - Parameter browser: The model to keep for this window's lifetime.
    init(browser: BrowserModel = BrowserModel(engine: WebKitPage())) {
        _browser = State(initialValue: browser)
    }

    var body: some View {
        BrowserView(model: browser)
            .frame(minWidth: 480, minHeight: 320)
            .onDisappear { browser.close() }
    }
}

#if DEBUG
    #Preview {
        MainWindow(browser: FakePage.preview("Flight feathers"))
    }
#endif
