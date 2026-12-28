#if DEBUG
    import Foundation

    /// A browser state that can be presented without a network or device.
    enum SampleScreen: String, CaseIterable {
        /// Offline.
        case offline
        /// Site unreachable.
        case unreachable
        /// Load failed.
        case unavailable
        /// Page stopped.
        case terminated
        /// Capture stopped.
        case callEnded
        /// Blocked by proxy kill switch.
        case proxyBlocked
        /// Certificate rejected.
        case certificate
        /// Safe Browsing warning.
        #if !PLUME_STORE
            case suspectedThreat
        #endif
        /// A website without a page at this address.
        case notFound
        /// A sign-in that reached its app.
        case sent
        /// A sign-in that was declined.
        case declined
        /// A sign-in whose app didn’t answer.
        case unanswered
        /// A sign-in that couldn’t return.
        case returnBlocked
        /// A damaged HTML file.
        case file
        /// Every drawing side by side.
        case drawings
        /// Back after a failure.
        case previous
        /// Insecure connection.
        case insecure
        /// Loading.
        case loading
        /// Empty tab.
        case empty
        /// Scripts blocked.
        case scripts
        /// Pop-up blocked.
        case popup
        /// Camera.
        case camera
        /// Microphone.
        case microphone
        /// Embedded site.
        case embedded
        /// Location.
        case location
        /// Site permission denied.
        case denied
        /// Mac permission denied.
        case system
        /// Active camera.
        case active
        /// Short message.
        case alert
        /// Long message.
        case long
        /// Website confirmation.
        case confirm
        /// Website reply.
        case reply
        /// Leave warning.
        case leave
        /// A server that asks for a name and password.
        case signIn
        /// The encrypted alternative for an old link.
        case upgrade

        /// The title in the Debug window picker.
        var title: LocalizedStringResource {
            switch self {
            case .offline: "Offline"
            case .unreachable: "Site unreachable"
            case .unavailable: "Load failed"
            case .callEnded: "Capture stopped"
            case .terminated: "Page stopped"
            case .proxyBlocked: "Proxy kill switch"
            case .certificate: "Certificate rejected"
            #if !PLUME_STORE
                case .suspectedThreat: "This site may be dangerous."
            #endif
            case .notFound: "Page not found"
            case .sent: "Sign-in sent to the app"
            case .declined: "Nothing was sent to the app"
            case .unanswered: "The app didn’t answer"
            case .returnBlocked: "Couldn’t return to the app"
            case .file: "Couldn’t open this HTML file"
            case .drawings: "All drawings"
            case .previous: "Back after a failure"
            case .insecure: "Insecure connection"
            case .loading: "Loading"
            case .empty: "Empty tab"
            case .scripts: "Scripts blocked"
            case .popup: "Pop-up blocked"
            case .camera: "Camera"
            case .microphone: "Microphone"
            case .embedded: "Embedded site"
            case .location: "Location"
            case .denied: "Site permission denied"
            case .system: "Mac permission denied"
            case .active: "Active camera"
            case .alert: "Short message"
            case .long: "Long message"
            case .confirm: "Website confirmation"
            case .reply: "Website reply"
            case .leave: "Leave warning"
            case .signIn: "Sign in"
            case .upgrade: "HTTPS upgrade"
            }
        }
    }
#endif
