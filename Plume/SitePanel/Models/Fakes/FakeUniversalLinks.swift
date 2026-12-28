import Foundation

/// A made-up connection between a website and an app, which opens nothing.
final class FakeUniversalLinks: UniversalLinks {
    /// The app that every address finds.
    var found: AppHandler?
    /// Whether the app accepts a page.
    var accepts: Bool
    /// The addresses handed to the app, in order.
    private(set) var opened: [WebAddress] = []

    /// Creates the connection.
    ///
    /// - Parameters:
    ///   - found: The app that every address finds.
    ///   - accepts: Whether the app accepts a page.
    init(_ found: AppHandler? = FakeUniversalLinks.example(), accepts: Bool = true) {
        self.found = found
        self.accepts = accepts
    }

    /// Creates an app that isn’t installed anywhere.
    ///
    /// - Parameters:
    ///   - name: The name on the button.
    ///   - build: What tells two versions of the app apart.
    /// - Returns: The app.
    static func example(_ name: String = "Birdhouse", build: UInt8 = 1) -> AppHandler {
        AppHandler(
            bundle: URL(filePath: "/Applications/\(name).app"), name: name, identifier: "com.example.birdhouse",
            team: "EXAMPLE123", build: Data([build]))
    }

    func app(for address: WebAddress) async -> AppHandler? { found }

    func open(_ address: WebAddress, in app: AppHandler) async -> Bool {
        guard accepts else { return false }
        opened.append(address)
        return true
    }
}
