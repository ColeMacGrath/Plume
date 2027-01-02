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
    @Environment(\.appearsActive) private var active
    @State private var ready: UUID?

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
            #if os(iOS)
                case .motion:
                    QuestionHeading(title: "Use motion and orientation?", symbol: "gyroscope", site: request.requester)
            #endif
            }
            if request.embedded {
                Text("Embedded in \(QuestionHeading.wrapped(request.site))")
                    .accessibilityLabel(Text("Embedded in \(request.site)"))
            }
            if request.resource == .location {
                LocationChoices(model: model, page: page, prompt: prompt, ready: active && ready == prompt.id)
            } else if request.resource == .screen {
                Text(
                    "All visible windows and notifications may be shared, even when you switch tabs. System audio stays off. Close this tab to stop sharing."
                )
                .font(Theme.body.weight(.medium))
                QuestionActions(spacing: Theme.space) {
                    Button("Don’t allow") { model.answer(prompt, on: page, allow: false) }
                        .keyboardShortcut(.cancelAction)
                        .focused($denying)
                    Button("Share once") { model.answer(prompt, on: page, allow: true) }
                        .disabled(!active || ready != prompt.id)
                }
                .defaultFocus($denying, true)
            } else {
                if !request.embedded, request.usesCapture {
                    Text(
                        "Plume remembers your choice until you quit. Access continues across tabs. Close this tab to stop access."
                    )
                    .font(Theme.body.weight(.medium))
                } else {
                    Text("Plume remembers your choice in this space until you quit.")
                        .font(Theme.body.weight(.medium))
                }
                QuestionActions(spacing: Theme.space) {
                    Button("Don’t allow") { model.answer(prompt, on: page, allow: false) }
                        .keyboardShortcut(.cancelAction)
                        .focused($denying)
                    Button("Allow") { model.answer(prompt, on: page, allow: true) }
                        .disabled(!active || ready != prompt.id)
                        .keyboardShortcut("a", modifiers: [.command, .shift])
                        .buttonStyle(.glass)
                }
                .defaultFocus($denying, true)
            }
        }
        .task(id: active ? prompt.id : nil) {
            ready = nil
            guard active else { return }
            do { try await Task.sleep(for: Theme.answerDelay) } catch { return }
            guard model.prompt(for: page) == prompt, !Task.isCancelled else { return }
            ready = prompt.id
        }
        .font(Theme.answer)
        .buttonStyle(.glass)
        .controlSize(Theme.answerControl)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#if DEBUG && os(macOS)
    #Preview {
        let example = SitePanelView.preview()
        if let prompt = example.model.question {
            DeviceQuestion(model: example.model, page: example.page, prompt: prompt)
        }
    }
#endif
