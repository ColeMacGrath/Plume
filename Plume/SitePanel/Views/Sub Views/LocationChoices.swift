import SwiftUI

/// The location durations and safe keyboard dismissal for a single site.
struct LocationChoices: View {
    /// The current space's permission state.
    let model: SitePanelModel
    /// The tab asking for location.
    let page: PageNavigation
    /// The exact request shown above these buttons.
    let prompt: SitePanelModel.Prompt

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space) {
            Text(
                "Deny or Escape closes other pages with one-time access. Reset and expiry close affected pages too. Save edits first."
            )
            #if DEBUG
                Text("In Debug, all choices end at quit.").font(Theme.body)
            #endif
            VStack(alignment: .leading, spacing: Theme.gap) {
                Button("Allow This Time Only") { model.allowLocation(prompt, on: page, for: .once) }
                    .keyboardShortcut("a", modifiers: [.shift, .command])
                if model.locationLimitReached {
                    Text("Reset another site’s location permission to remember more sites.")
                } else {
                    Button("Allow for a Day") { model.allowLocation(prompt, on: page, for: .day) }
                    Button("Allow Forever") { model.allowLocation(prompt, on: page, for: .forever) }
                }
                Button("Deny") { model.answer(prompt, on: page, allow: false) }
                    .keyboardShortcut(.cancelAction)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
