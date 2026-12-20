import SwiftUI

/// A native question with the requester and its embedding site.
struct DeviceQuestion: View {
    /// The space receiving the answer.
    let model: SitePanelModel
    /// The tab that initiated the request.
    let page: PageNavigation
    /// The exact question displayed to the person.
    let prompt: SitePanelModel.Prompt

    @FocusState private var denying: Bool

    var body: some View {
        let request = prompt.request
        VStack(alignment: .leading, spacing: Theme.inset) {
            switch request.resource {
            case .camera: QuestionHeading(title: "Use your camera?", symbol: "video.fill", site: request.requester)
            case .microphone:
                QuestionHeading(title: "Use your microphone?", symbol: "mic.fill", site: request.requester)
            case .both:
                QuestionHeading(title: "Use your camera and microphone?", symbol: "video.fill", site: request.requester)
            case .screen:
                QuestionHeading(
                    title: "Share your entire screen?", symbol: "rectangle.on.rectangle", site: request.requester)
            case .location:
                QuestionHeading(title: "Use your location?", symbol: "location.fill", site: request.requester)
            }
            if request.embedded {
                Text("Embedded in \(QuestionHeading.wrapped(request.site))")
                    .accessibilityLabel(Text("Embedded in \(request.site)"))
            }
            if request.resource == .location {
                LocationChoices(model: model, page: page, prompt: prompt)
            } else if request.resource == .screen {
                Text(
                    "All visible windows and notifications may be shared, even when you switch tabs. System audio stays off. End the call in the sidebar to stop all access."
                )
                .font(Theme.body.weight(.medium))
                HStack(spacing: Theme.space) {
                    Button("Don’t allow") { model.answer(prompt, on: page, allow: false) }
                        .keyboardShortcut(.cancelAction)
                        .focused($denying)
                    Button("Share once") { model.answer(prompt, on: page, allow: true) }
                }
                .defaultFocus($denying, true)
            } else {
                if page.engine == .chromium {
                    Text(
                        "Plume remembers your choice until you quit. Calls continue across tabs. Use the sidebar to end a call."
                    )
                    .font(Theme.body.weight(.medium))
                } else {
                    Text("Plume remembers your choice in this space until you quit.")
                        .font(Theme.body.weight(.medium))
                }
                HStack(spacing: Theme.space) {
                    Button("Don’t allow") { model.answer(prompt, on: page, allow: false) }
                        .keyboardShortcut(.cancelAction)
                        .focused($denying)
                    Button("Allow") { model.answer(prompt, on: page, allow: true) }
                        .keyboardShortcut("a", modifiers: [.command, .shift])
                        .buttonStyle(.glass)
                }
                .defaultFocus($denying, true)
            }
        }
        .font(.callout)
        .buttonStyle(.glass)
        .controlSize(.regular)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#if DEBUG
    #Preview {
        let example = SitePanelView.preview()
        if let prompt = example.model.question {
            DeviceQuestion(model: example.model, page: example.page, prompt: prompt)
        }
    }
#endif
