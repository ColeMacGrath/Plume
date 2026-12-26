import Foundation
import XPC

/// The Mac service that decodes pictures one at a time for one signed browser.
@main nonisolated enum ImageService {
    /// Accepts only the enclosing app with the matching Debug or Release identity.
    static func main() throws {
        guard let service = Bundle.main.bundleIdentifier, service.hasSuffix(".Images") else { return }
        let listener = try XPCListener(
            service: service, targetQueue: DispatchQueue(label: service),
            requirement: .isFromSameTeam(andMatchesSigningIdentifier: String(service.dropLast(7)))
        ) { request in
            request.accept { (message: XPCDictionary) -> XPCDictionary? in ImageDecoder.answer(message) }
        }
        withExtendedLifetime(listener) { dispatchMain() }
    }
}
