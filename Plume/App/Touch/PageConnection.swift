import SwiftUI

/// Lets one page ask for the camera, the microphone and the location for as long as it is on screen.
struct PageConnection: View {
    /// The state of the page.
    let page: PageNavigation
    /// The answers to websites that ask for something.
    let permissions: SitePanelModel

    var body: some View {
        Color.clear
            .onAppear { permissions.attach(page) }
            .onDisappear { permissions.detach(page) }
    }
}
