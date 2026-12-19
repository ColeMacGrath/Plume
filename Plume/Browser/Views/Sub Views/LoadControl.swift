import SwiftUI

/// The reload command, replaced by stop while a request is running.
struct LoadControl: View {
    /// The page receiving the command.
    let model: BrowserModel

    var body: some View {
        let loading = model.navigation.isLoading
        Button {
            model.perform(loading ? .stop : .reload)
        } label: {
            Group {
                if loading {
                    Label("Stop", systemImage: "xmark")
                } else {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
            }
            .labelStyle(.iconOnly)
            .frame(width: Theme.icon, height: Theme.row)
            .contentShape(Rectangle())
        }
        .help(loading ? Text("Stop") : Text("Reload"))
    }
}

#if DEBUG
    #Preview { LoadControl(model: FakePage.preview()) }
    #Preview("Stop") { LoadControl(model: FakePage.website(progress: 0.45)) }
#endif
