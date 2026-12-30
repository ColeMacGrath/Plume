import SwiftUI

/// Says when the list of Chrome extensions can’t be read or saved, and offers the way out.
struct ChromeStoreNotice: View {
    /// The app’s installer.
    let store: ChromeStore
    @State private var asking = false
    @State private var working = false
    @State private var failed = false

    var body: some View {
        if store.unreadable || !store.revoked.isEmpty {
            GroupBox {
                HStack(spacing: Theme.inset) {
                    VStack(alignment: .leading, spacing: Theme.gap) {
                        Label(title, systemImage: "exclamationmark.triangle").font(.headline)
                        Text(explanation).fixedSize(horizontal: false, vertical: true)
                        if failed { Text("That didn’t work. Check the free space on this Mac and try again.") }
                    }
                    Spacer()
                    if working { ProgressView().controlSize(.small).accessibilityLabel("Applying…") }
                    if store.unreadable {
                        Button("Start Over…") { asking = true }
                    } else {
                        Button("Try Again") { run { await store.retry() } }
                    }
                }
                .disabled(working)
                .padding(Theme.inset)
            }
            .accessibilityIdentifier("chromeStoreNotice")
            .confirmationDialog("Start with an empty list?", isPresented: $asking) {
                Button("Start Over") { run { await store.startOver() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Plume sets the old file aside and doesn’t delete it. Add your extensions again from the store.")
            }
        }
    }

    private var title: LocalizedStringKey {
        store.unreadable ? "Plume can’t read its list of Chrome extensions" : "Plume couldn’t save a change"
    }

    private var explanation: LocalizedStringKey {
        store.unreadable
            ? "None of them run until you decide. The file stays as it is."
            : "The Chrome Web Store withdrew an extension. It is off and stays off, but the saved list doesn’t say so yet."
    }

    private func run(_ work: @escaping () async -> Bool) {
        working = true
        Task {
            failed = await !work()
            working = false
        }
    }
}
