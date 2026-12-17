import SwiftUI

/// The reload command, replaced by stop while a request is running.
struct LoadControl: View {
    /// The page receiving the command.
    let model: BrowserModel

    var body: some View {
        if model.navigation.isLoading {
            Button("Stop", systemImage: "xmark") { model.perform(.stop) }
                .keyboardShortcut(".")
        } else {
            Button("Reload", systemImage: "arrow.clockwise") { model.perform(.reload) }
                .keyboardShortcut("r")
        }
    }
}

#if DEBUG
    #Preview { LoadControl(model: FakePage.preview()) }
    #Preview("Stop") { LoadControl(model: FakePage.website(progress: 0.45)) }
#endif
