import SwiftUI

/// Asks which search engine to use when Plume can’t read the saved choice.
///
/// Only a search brings it up. Plume never sends the words anywhere by itself, so the person searches again.
struct SearchEngineQuestion: ViewModifier {
    @Environment(\.appearsActive) private var active
    @State private var isAsking = false
    private let providers = SearchProviders.shared

    func body(content: Content) -> some View {
        content
            .onChange(of: providers.refusals) { if active { isAsking = true } }
            .alert("Which search engine should Plume use?", isPresented: $isAsking) {
                ForEach(providers.all) { engine in
                    Button {
                        providers.choice = engine.shortcut
                    } label: {
                        Text(verbatim: engine.name)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "Plume can’t read the search engine you chose, so it didn’t search. You can change this later in Settings."
                )
            }
    }
}

#if DEBUG
    #Preview { Text(verbatim: "Plume").modifier(SearchEngineQuestion()) }
#endif
