import Foundation

/// The browser engine that draws a page.
nonisolated enum EngineKind: String, CaseIterable, Codable, Sendable {
    /// Apple's WebKit, inside Plume's own process boundary.
    case webKit
    #if !PLUME_STORE
        /// Chromium, in Plume's separate engine process with its own extensions.
        case chromium
    #endif

    #if !PLUME_STORE
        /// The name shown in menus and Settings.
        var title: LocalizedStringResource {
            switch self {
            case .webKit: "WebKit"
            case .chromium: "Chromium"
            }
        }

        /// The other engine, for the swap command.
        var other: Self { self == .webKit ? .chromium : .webKit }
    #endif
}
