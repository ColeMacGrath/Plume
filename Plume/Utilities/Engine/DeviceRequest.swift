import Foundation

/// An HTTPS permission scoped to a top-level site and a requesting frame.
struct DeviceRequest: Hashable {
    /// The requested capability.
    enum Resource: Hashable {
        /// Video capture.
        case camera
        /// Audio capture.
        case microphone
        /// Both audio and video.
        case both
        /// One request to share the desktop without system audio.
        case screen
        /// Geographic position.
        case location
        #if os(iOS)
            /// How the device moves and which way it points.
            case motion
        #endif

        /// Maps only the exact device combinations offered by the signed engine.
        ///
        /// - Parameter mask: CEF flags after removal of optional desktop audio.
        /// - Returns: A prompt resource, or nil for mixed or unknown flags.
        static func chromium(_ mask: Int64) -> Self? {
            switch mask {
            case 1: .microphone
            case 2: .camera
            case 3: .both
            case 8: .screen
            default: nil
            }
        }

    }

    /// The top-level site, including any nonstandard port.
    let site: String
    /// The requesting site, including any nonstandard port.
    let requester: String
    /// Whether the requester is a subframe.
    let embedded: Bool
    /// The resource requested by this frame.
    private(set) var resource: Resource

    /// Whether the answer starts a camera, microphone or screen stream that Plume can end.
    var usesCapture: Bool {
        switch resource {
        case .camera, .microphone, .both, .screen: true
        default: false
        }
    }

    /// Individual permissions that must all agree for this request.
    var capabilities: [Self] {
        guard resource == .both else { return [self] }
        var video = self
        video.resource = .camera
        var audio = self
        audio.resource = .microphone
        return [video, audio]
    }

    /// Validates a request against a committed secure page.
    ///
    /// - Parameters:
    ///   - location: The committed page and transport evidence.
    ///   - origin: The page origin reported by WebKit.
    ///   - frame: The initiating frame's origin.
    ///   - embedded: Whether the initiator is a subframe.
    ///   - resource: The capability requested.
    init?(location: PageLocation, origin: String, frame: String, embedded: Bool, resource: Resource) {
        guard case .web(let address, true) = location, address.url.scheme?.lowercased() == "https",
            resource != .screen || !embedded, Self.authority(address) == origin, embedded || origin == frame,
            let url = URL(string: "https://" + frame), let checked = WebAddress(url), checked.authority == frame
        else { return nil }
        site = origin
        requester = frame
        self.embedded = embedded
        self.resource = resource
    }

    /// Normalizes the standard HTTPS port for comparisons.
    ///
    /// - Parameter address: A checked HTTPS address.
    /// - Returns: Its ASCII authority without an explicit default port.
    nonisolated static func authority(_ address: WebAddress) -> String {
        address.url.port == 443 ? String(address.authority.dropLast(4)) : address.authority
    }
}

/// A visible page's connection to the space's native permission controls.
protocol DeviceDelegate: AnyObject {
    /// Loads saved location choices before handling the first request.
    ///
    /// - Returns: Whether a grant can be considered in this space.
    func prepareLocation() async -> Bool

    /// Requests a decision for one validated origin pair.
    ///
    /// - Parameters:
    ///   - request: The requested access.
    ///   - page: The presenting page.
    ///   - reply: Receives the decision once.
    func request(_ request: DeviceRequest, on page: PageNavigation, reply: @escaping (Bool) -> Void)

    /// Denies any outstanding question from this page.
    ///
    /// - Parameter page: The page leaving its document.
    func cancel(_ page: PageNavigation)
}
