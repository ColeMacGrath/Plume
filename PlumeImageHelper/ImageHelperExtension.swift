import ExtensionFoundation
import XPC

/// Decodes website pictures on iPhone and iPad, away from the app and its data.
///
/// The system runs it with its strictest protections, and only Plume can reach it.
@main struct ImageHelperExtension: AppExtension {
    // The system reads both names while building, so they can't come from a setting. They match PLUME_BUNDLE_ID and
    // PLUME_BUNDLE_SUFFIX in Plume.xcconfig.
    #if DEBUG
        @AppExtensionPoint.Bind var extensionPoint: AppExtensionPoint {
            AppExtensionPoint.Identifier(host: "com.moisesCordova.Plume.debug", name: "images")
        }
    #else
        @AppExtensionPoint.Bind var extensionPoint: AppExtensionPoint {
            AppExtensionPoint.Identifier(host: "com.moisesCordova.Plume", name: "images")
        }
    #endif

    /// Answers each request with raw pixels, or with nothing for a picture that isn’t acceptable.
    var configuration: some AppExtensionConfiguration {
        ConnectionHandler { request in
            request.accept { (message: XPCDictionary) -> XPCDictionary? in ImageDecoder.answer(message) }
        }
    }
}
