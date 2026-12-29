import Foundation

/// An in-memory handoff between two web views belonging to the same tab.
struct PageRestoration {
    /// The requested first destination or last committed address on wake, or nil for the built-in article.
    let address: WebAddress?
    /// The last finite viewport offset, used when reloading the same document.
    var offset: CGPoint?
    /// The opaque state returned by the engine, never encoded for storage.
    var interaction: Any?
    /// A temporary, noninteractive picture of a completed page.
    var picture: PlatformImage?
    /// The confirmed HTTP destination used to create a fresh, isolated view.
    var httpVisit: HTTPDestination?
    /// A temporary store passed only between confirmed services in the same local tab.
    var localSession: LocalHTTPSession?
    /// The engine the person picked for this tab with the swap command, overriding the space's rules.
    var engine: EngineKind?
    /// Whether the person opens the page again after its process ended.
    var isReopened = false
}

/// The conditions that make it unsafe to discard the page.
nonisolated struct PageActivity: Equatable, Sendable {
    /// Whether a page is playing media.
    var playing = false
    /// Whether the camera is active or muted.
    var camera = false
    /// Whether the microphone is active or muted.
    var microphone = false
    /// Whether an edit could be lost, including when inspection fails.
    var possibleEdits = false

    /// Whether this activity requires a live page.
    var mustStayAwake: Bool { playing || camera || microphone || possibleEdits }
}
