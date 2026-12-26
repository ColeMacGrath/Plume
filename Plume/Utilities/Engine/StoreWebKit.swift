#if PLUME_STORE
    import WebKit

    /// The App Store's stand-in for the private switches, which answers that none exists.
    ///
    /// Apple allows only public API there, so the file with the real switches is left out of the build. Callers
    /// already treat a missing switch as a protection that is off, and refuse whatever depended on it.
    nonisolated struct PrivateWebKit: Sendable, Equatable {
        /// The one value callers ask.
        static let live = Self()

        /// Outcome of asking for a switch.
        nonisolated enum SwitchResult: Sendable, Equatable {
            /// The value was applied. The App Store version never returns this.
            case applied
            /// The switch doesn’t exist in this version.
            case unavailable(selector: String)
            /// The previous protection could not be restored. The App Store version never returns this.
            case restorationFailed(selector: String)

            /// Whether the switch was applied successfully.
            var isApplied: Bool { self == .applied }
        }

        /// Names WebKit’s own download item in a page’s menu, so Plume’s can take its place.
        ///
        /// - Parameter image: Whether the item saves a picture instead of a linked file.
        /// - Returns: The end of the identifier that every menu item shows publicly.
        static func downloadMenuIdentifier(image: Bool) -> String? {
            image ? "DownloadImage" : "DownloadLinkedFile"
        }

        /// Refuses a playback exception, so pages keep asking for a tap.
        ///
        /// - Parameters:
        ///   - allowed: The requested policy, which has no effect.
        ///   - preferences: The preferences left unchanged.
        /// - Returns: Always an unavailable result.
        @MainActor func setAutoplay(_ allowed: Bool, on preferences: WKWebpagePreferences) -> SwitchResult {
            .unavailable(selector: "autoplay")
        }

        /// Reports that a live page can’t lose a playback exception, which it never had.
        ///
        /// - Parameters:
        ///   - view: The page left unchanged.
        ///   - preferences: The preferences left unchanged.
        /// - Returns: Always an unavailable result.
        @MainActor func revokeAutoplay(in view: WKWebView, preferences: WKWebpagePreferences) -> SwitchResult {
            .unavailable(selector: "autoplay")
        }

        /// Reports that peer connections can’t be turned off, so what needs that must not open.
        ///
        /// - Parameter preferences: The preferences left unchanged.
        /// - Returns: Always an unavailable result.
        @MainActor func disablePeerConnections(on preferences: WKPreferences) -> SwitchResult {
            .unavailable(selector: "peers")
        }
    }
#endif
