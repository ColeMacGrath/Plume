import Foundation

/// A page of Plume’s own website that Settings links to.
nonisolated enum WebsitePage: String, CaseIterable, Sendable {
    /// What Plume does with a person’s data.
    case privacy
    /// How to get help.
    case support

    /// The start of every address, and the only place that names the website.
    private static let home = "https://colemacgrath.github.io/Plume/"

    /// The words of the link.
    var title: LocalizedStringResource {
        switch self {
        case .privacy: "Privacy Policy"
        case .support: "Support"
        }
    }

    /// Returns the address in the language the app shows.
    ///
    /// The website has English and Spanish pages, like the app. Every other language gets the English ones.
    ///
    /// - Parameter language: A language identifier such as `es-419`, by default the one Plume’s own words appear in.
    /// - Returns: The address, or `nil` if it isn’t a web address, which a test rules out.
    func address(in language: String? = Bundle.main.preferredLocalizations.first) -> WebAddress? {
        let isSpanish = language.map { Locale.Language(identifier: $0).languageCode == .spanish } ?? false
        return URL(string: Self.home + (isSpanish ? "es/" : "") + rawValue + "/").flatMap(WebAddress.init)
    }
}
