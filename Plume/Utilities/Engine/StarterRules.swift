import WebKit

/// The small, independent rule set installed before a page can start making network requests.
final class StarterRules {
    /// One immutable list, without any space or browsing identifiers.
    static let shared = StarterRules()

    /// Third-party tracking hosts blocked during startup and after an extension failure.
    static let source = #"""
        [
          {"trigger":{"url-filter":"^https?://([^/]+\\.)?doubleclick\\.net/","load-type":["third-party"]},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^https?://([^/]+\\.)?google-analytics\\.com/","load-type":["third-party"]},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^https?://([^/]+\\.)?googlesyndication\\.com/","load-type":["third-party"]},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^https?://connect\\.facebook\\.net/","load-type":["third-party"]},"action":{"type":"block"}}
        ]
        """#

    private var compiling: Task<WKContentRuleList?, Never>?
    private var ready: WKContentRuleList?
    private let compile: () async throws -> WKContentRuleList?

    /// Creates a shared compiler or a delayed, controlled alternative.
    ///
    /// - Parameter compile: The operation that creates the rule list.
    init(
        compile: @escaping () async throws -> WKContentRuleList? = {
            try await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "plume.starter.1", encodedContentRuleList: StarterRules.source)
        }
    ) {
        self.compile = compile
    }

    /// Waits for compilation, coalescing concurrent first requests.
    ///
    /// - Returns: The compiled list, or nil to stop the load on failure.
    func rules() async -> WKContentRuleList? {
        if let ready { return ready }
        if let compiling { return await compiling.value }
        let task = Task { [compile] in try? await compile() }
        compiling = task
        let result = await task.value
        ready = result
        compiling = nil
        return result
    }
}
