import Foundation

/// What Plume has to say about the page on screen, in words.
///
/// Mac, iPhone and iPad decide it the same way. ``BrowsingNotice`` shows it in the style of each one.
struct PageWarning: Equatable {
    /// The whole sentence.
    ///
    /// Only a checked address ever becomes part of it.
    let text: String
    /// The device that the system withholds, or nil for an open connection or missing protection.
    let device: DeviceRequest.Resource?

    /// The picture beside the words.
    var symbol: String {
        switch device {
        case .microphone: "mic.slash"
        case .camera: "video.slash"
        case .location: "location.slash"
        default: openConnection
        }
    }

    #if os(macOS)
        private var openConnection: String { "exclamationmark.shield" }
    #else
        // The address on the main button shows the same one.
        private var openConnection: String { "lock.open.trianglebadge.exclamationmark" }
    #endif

    /// Reads the state of a page.
    ///
    /// The result is nil when there is nothing to say, or no website.
    ///
    /// - Parameters:
    ///   - page: The page on screen.
    ///   - safeBrowsing: Whether the owner wants Chromium pages checked for phishing.
    init?(_ page: PageNavigation?, safeBrowsing: Bool = false) {
        guard let page, case .web(let address, _) = page.location else { return nil }
        if let denied = page.systemDenial, let text = Self.text(for: denied) {
            self.text = text
            device = denied
            return
        }
        device = nil
        if address.url.scheme == "http" {
            let site = address.authority + (address.url.port == nil ? ":80" : "")
            guard page.httpExceptions?.allows(site) == true else { return nil }
            text = String(localized: "Unencrypted HTTP connection to \(site).")
            return
        }
        #if PLUME_STORE
            return nil
        #else
            guard safeBrowsing && page.engine == .chromium && !page.threatChecked && !page.checkingThreat else {
                return nil
            }
            text = String(
                localized: "Safe Browsing unavailable. Plume can’t check this page for phishing or malware right now.")
        #endif
    }

    #if os(macOS)
        private static func text(for device: DeviceRequest.Resource) -> String? {
            switch device {
            case .microphone:
                String(
                    localized:
                        "macOS blocked the microphone. In System Settings → Privacy & Security → Microphone, allow Plume, then retry the call."
                )
            case .camera:
                String(
                    localized:
                        "macOS blocked the camera. In System Settings → Privacy & Security → Camera, allow Plume, then retry the call."
                )
            case .location:
                String(
                    localized:
                        "macOS blocked your location. In System Settings → Privacy & Security → Location Services, allow Plume, then reload the page."
                )
            default: nil
            }
        }
    #else
        private static func text(for device: DeviceRequest.Resource) -> String? {
            switch device {
            case .microphone:
                String(localized: "The microphone is off for Plume. Turn it on in Settings, then retry the call.")
            case .camera:
                String(localized: "The camera is off for Plume. Turn it on in Settings, then retry the call.")
            case .location:
                String(localized: "Location is off for Plume. Turn it on in Settings, then reload the page.")
            default: nil
            }
        }
    #endif
}
