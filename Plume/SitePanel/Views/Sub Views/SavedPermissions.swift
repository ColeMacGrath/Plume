import SwiftUI

/// The requesting sites and their device choices for the current address.
struct SavedPermissions: View {
    /// The space holding the answers.
    let model: SitePanelModel
    /// Individual devices in the order of the answers.
    let entries: [DeviceRequest]

    var body: some View {
        VStack(spacing: Theme.compact) {
            ForEach(entries, id: \.self) { request in
                if let allowed = model.decision(for: request) {
                    HStack {
                        if request.embedded { Text("Embedded") } else { Text("Main page") }
                        Text(verbatim: request.requester).font(Theme.body.monospaced().weight(.semibold))
                        switch request.resource {
                        case .screen: Text("Screen access")
                        case .camera: Text("Camera")
                        case .microphone: Text("Microphone")
                        case .location: Text("Location")
                        case .both: Text("Camera and microphone")
                        #if os(iOS)
                            case .motion: Text("Motion and orientation")
                        #endif
                        }
                        if request.resource == .location, let duration = model.locationDuration(for: request.site) {
                            switch duration {
                            case .until(let end):
                                Text("Until \(end, format: .dateTime.hour().minute().month().day())")
                            case .untilReset: Text("Until reset")
                            }
                        } else if allowed {
                            Text("Allowed")
                        } else {
                            Text("Blocked")
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

#if DEBUG && os(macOS)
    #Preview {
        let example = SitePanelView.preview(denied: true)
        SavedPermissions(model: example.model, entries: example.model.history["birds.example"] ?? [])
    }
#endif
