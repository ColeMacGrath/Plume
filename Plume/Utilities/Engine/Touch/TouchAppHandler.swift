// plume-allow: only UIApplication can say whether another app opened a link.
import UIKit

/// The app that iOS would open for an ``AppLink``.
///
/// iOS doesn’t tell one app which other app answers a link, so the question names the kind of link.
nonisolated struct AppHandler: Sendable, Equatable {
    /// The link’s scheme, which the question shows.
    let name: String
    /// Nothing more is known about the app.
    let summary = ""

    /// Names the kind of link.
    ///
    /// - Parameter link: The link that a page wants to open.
    /// - Returns: The description to show before the person agrees.
    @MainActor static func find(for link: AppLink) async -> AppHandler? { AppHandler(name: link.scheme) }

    /// Hands the approved link to iOS, which opens the app or does nothing when none answers.
    ///
    /// - Parameters:
    ///   - link: The approved link.
    ///   - handler: The description that the person agreed to.
    @MainActor static func open(_ link: AppLink, with handler: AppHandler) async {
        _ = await UIApplication.shared.open(link.url, options: [:])
    }
}
