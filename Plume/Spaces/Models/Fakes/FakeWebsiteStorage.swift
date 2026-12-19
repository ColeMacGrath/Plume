#if DEBUG
    /// Records page requests and simulates deletion without using WebKit.
    final class FakeWebsiteStorage: WebsiteStorage {
        private let makePage: () -> any PageEngine
        /// How often this space was asked to supply a page.
        private(set) var requests = 0
        /// How often removal was requested.
        private(set) var removals = 0
        /// A simulated failure for the next attempt.
        var failure: (any Error)?

        /// Creates a test store with a supplied page factory.
        ///
        /// - Parameter makePage: Creates the fake page on demand.
        init(makePage: @escaping () -> any PageEngine) {
            self.makePage = makePage
        }

        func page(restoring restoration: PageRestoration) -> any PageEngine {
            requests += 1
            return makePage()
        }

        func removal(for address: WebAddress) async -> WebsiteRemoval? { nil }

        func remove() async throws {
            removals += 1
            if let failure { throw failure }
        }
    }
#endif
