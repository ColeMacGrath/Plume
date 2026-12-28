/// The destination shared by the Settings scene and privacy shortcuts.
enum PrivacySection: Hashable {
    /// Engine choice, threat protection and engine storage.
    case browser
    /// HTTP exceptions, location, local files and playback.
    case sites
    #if !PLUME_STORE
        /// Proxy routing and the kill switch.
        case proxy
    #endif
}
