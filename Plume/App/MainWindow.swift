import SwiftUI

/// The content of a Plume window, empty until the first flow joins it.
struct MainWindow: View {
    var body: some View {
        Color.clear
            .frame(minWidth: 480, minHeight: 320)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(
                Text("Empty window", comment: "Read aloud by VoiceOver for a window that has nothing in it.")
            )
    }
}

#Preview {
    MainWindow()
}
