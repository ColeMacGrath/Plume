#if DEBUG
    import SwiftUI

    /// The offline screen gallery entry in the development build.
    struct TestScreenCommands: Commands {
        @Environment(\.openWindow) private var openWindow

        var body: some Commands {
            CommandMenu("Debug") {
                Button("Test Screens") { openWindow(id: "test-screens") }
            }
        }
    }
#endif
