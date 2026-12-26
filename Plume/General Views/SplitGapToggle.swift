import SwiftUI

/// The same choice in Settings.
struct SplitGapToggle: View {
    @AppStorage(SplitGap.key) private var hidden = false

    var body: some View {
        Toggle("Hide the gap in split view", isOn: $hidden).toggleStyle(.switch)
            .accessibilityIdentifier("splitGap")
    }
}
