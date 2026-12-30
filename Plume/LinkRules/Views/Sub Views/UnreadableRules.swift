import SwiftUI

/// Removes link rules that this device can’t read, after asking.
struct UnreadableRules: View {
    /// The rules of this installation.
    let model: LinkRulesModel
    @State private var isAsking = false

    var body: some View {
        Button("Remove unreadable rules…", role: .destructive) { isAsking = true }
            .confirmationDialog("Remove all link rules on this device?", isPresented: $isAsking) {
                Button("Remove rules", role: .destructive) { Task { await model.startOver() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Plume can’t read them, so links already open in the current space. You can add rules again.")
            }
    }
}

#if DEBUG
    #Preview { UnreadableRules(model: LinkRulesModel(storage: nil)).padding() }
#endif
