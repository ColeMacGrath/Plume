import SwiftUI

/// Lets the person decide before a saved page loads, after Plume stopped twice in a row while opening one.
struct RestoreQuestion: ViewModifier {
    /// The window.
    let stage: Stage
    /// What Plume noticed about the last launches.
    let restores: RestoreWatch
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .alert("Plume stopped while opening your last page.", isPresented: .constant(restores.asks)) {
                Button("Start with a new tab") { restores.settle() }
                    .keyboardShortcut(.defaultAction)
                Button("Review saved tabs") {
                    restores.settle()
                    stage.openGrid()
                }
            } message: {
                Text("It happened twice in a row. Your tabs are still here, and each one waits until you open it.")
            }
            .task {
                guard !restores.asks else { return }
                do { try await Task.sleep(for: RestoreWatch.settling) } catch { return }
                restores.settle()
            }
            .onChange(of: phase) {
                // Leaving the app is no failure. An open question stays until the person answers it.
                if phase != .active, !restores.asks { restores.settle() }
            }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { stage in
            Color.clear.modifier(RestoreQuestion(stage: stage, restores: .example))
        }
    }
#endif
