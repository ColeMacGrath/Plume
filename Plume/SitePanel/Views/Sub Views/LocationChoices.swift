import SwiftUI

extension FocusedValues {
    /// The exact location question shown in the focused window.
    @Entry var locationPrompt: SitePanelModel.Prompt?
}

/// The location durations and safe keyboard dismissal for a single site.
struct LocationChoices: View {
    /// The current space's permission state.
    let model: SitePanelModel
    /// The tab asking for location.
    let page: PageNavigation
    /// The exact request shown above these buttons.
    let prompt: SitePanelModel.Prompt
    /// Enables grants after the native question has settled.
    var ready = false

    @FocusState private var denying: Bool

    @ViewBuilder private var durations: some View {
        Button("Allow This Time Only", systemImage: "location") {
            model.allowLocation(prompt, on: page, for: .once)
        }
        .keyboardShortcut("a", modifiers: [.shift, .command])
        if !model.locationLimitReached {
            Button("Allow for a Day", systemImage: "clock") {
                model.allowLocation(prompt, on: page, for: .day)
            }
            Divider()
            Button("Allow Forever", systemImage: "infinity") {
                model.allowLocation(prompt, on: page, for: .forever)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Text(
                "Deny or Escape closes other pages with one-time access. Reset and expiry close affected pages too. Save edits first."
            )
            #if DEBUG
                Text("In Debug, all choices end at quit.").font(.caption)
            #endif
            if model.locationLimitReached {
                Text("Reset another site’s location permission to remember more sites.")
            }
            HStack(spacing: Theme.gap) {
                Button("Deny") { model.answer(prompt, on: page, allow: false) }
                    .keyboardShortcut(.cancelAction)
                    .focused($denying)
                ChoiceMenu {
                    durations
                } label: {
                    Text("Allow").lineLimit(1)
                }
                .buttonStyle(.glass)
                .disabled(!ready)
                .accessibilityIdentifier("locationDuration")
                .accessibilityHint("Choose how long to share your location.")
            }
            .defaultFocus($denying, true)
            .focusedSceneValue(\.locationPrompt, ready ? prompt : nil)
        }
    }
}

#if DEBUG
    #Preview {
        let example = SitePanelView.preview()
        if let site = example.page.secureSite,
            let request = DeviceRequest(
                location: example.page.location, origin: site, frame: site, embedded: false, resource: .location)
        {
            LocationChoices(model: example.model, page: example.page, prompt: .init(request: request))
        }
    }
#endif
