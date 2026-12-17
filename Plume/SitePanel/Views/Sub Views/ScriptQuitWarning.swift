import SwiftUI

/// Keeps a failed block in effect until the user explicitly accepts losing it.
struct ScriptQuitWarning: View {
    /// Returns to the open tabs.
    let cancel: () -> Void
    /// Confirms leaving with temporary blocks still unsaved.
    let quit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Quit without saving JavaScript blocks?", systemImage: "exclamationmark.triangle")
                .font(.headline)
            Text("Some sites may run JavaScript next time. Cancel to keep the temporary blocks.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Quit Without Saving", role: .destructive, action: quit)
            }
        }
        .frame(maxWidth: 360)
        .padding(24)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 18))
        .padding()
    }
}

#if DEBUG
    #Preview("Temporary blocks") { ScriptQuitWarning(cancel: {}, quit: {}) }
#endif
