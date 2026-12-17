import SwiftUI

/// A native question with the requester and its embedding site.
struct DeviceQuestion: View {
    /// The space receiving the answer.
    let model: SitePanelModel
    /// The tab that initiated the request.
    let page: PageNavigation
    /// The exact question displayed to the person.
    let prompt: SitePanelModel.Prompt

    var body: some View {
        let request = prompt.request
        VStack(alignment: .leading, spacing: 10) {
            Group {
                switch request.resource {
                case .camera: Label("Use your camera?", systemImage: "video")
                case .microphone: Label("Use your microphone?", systemImage: "mic")
                case .both: Label("Use your camera and microphone?", systemImage: "video")
                case .location: Label("Use your location?", systemImage: "location")
                }
            }
            .font(.headline)
            Text(request.requester)
                .font(.body.monospaced().weight(.semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .textSelection(.enabled)
            if request.embedded {
                Text("Embedded in \(request.site)")
            }
            if request.resource == .location {
                LocationChoices(model: model, page: page, prompt: prompt)
            } else {
                Text("Plume remembers your choice in this space until you quit.")
                HStack {
                    Spacer()
                    Button("Don’t allow") { model.answer(prompt, on: page, allow: false) }
                        .keyboardShortcut(.cancelAction)
                    Button("Allow") { model.answer(prompt, on: page, allow: true) }
                        .keyboardShortcut("a", modifiers: [.command, .shift])
                        .buttonStyle(.borderedProminent)
                }
            }
        }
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
