import WebKit

/// The small, independent rule set installed before a page can start making network requests.
final class StarterRules {
    /// One immutable list, without any space or browsing identifiers.
    static let shared = StarterRules()

    /// Third-party tracking hosts blocked during startup and after an extension failure.
    static let source = #"""
        [
          {"trigger":{"url-filter":"^https?://([^/]+\\.)?doubleclick\\.net[:/]","load-type":["third-party"]},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^https?://([^/]+\\.)?google-analytics\\.com[:/]","load-type":["third-party"]},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^https?://([^/]+\\.)?googlesyndication\\.com[:/]","load-type":["third-party"]},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^https?://connect\\.facebook\\.net[:/]","load-type":["third-party"]},"action":{"type":"block"}}
        ]
        """#

    /// Constructs the deny-by-default resource rules for one approved local endpoint.
    ///
    /// - Parameter visit: A checked private IPv4 literal and port.
    /// - Returns: Encoded WebKit rules, or nil for an ineligible visit.
    static func routerSource(for visit: HTTPDestination) -> String? {
        guard visit.isRouter, let address = WebAddress(visit.plain) else { return nil }
        // Only canonical decimal octets and an optional numeric port reach this expression.
        let origin = address.authority.replacingOccurrences(of: ".", with: "[.]")
        return #"""
            [
              {"trigger":{"url-filter":".*"},"action":{"type":"block"}},
              {"trigger":{"url-filter":"^http://\#(origin)/"},"action":{"type":"ignore-previous-rules"}},
              {"trigger":{"url-filter":"^ws://\#(origin)/"},"action":{"type":"ignore-previous-rules"}}
            ]
            """#
    }

    /// Compiles a separate origin filter for a confirmed private visit.
    ///
    /// - Parameter visit: A checked private IPv4 literal and port.
    /// - Returns: A resource filter or nil if WebKit cannot enforce it. The staging directory
    ///   is removed after compilation to keep private addresses out of the shared rule store.
    static func routerRules(for visit: HTTPDestination) async -> WKContentRuleList? {
        guard let rules = routerSource(for: visit) else { return nil }
        return await isolated(rules)
    }

    /// Compiles sensitive rules once, outside WebKit’s shared rule store.
    /// - Parameter rules: Validated source containing private routing choices.
    /// - Returns: The retained compiled list, or nil to deny the request.
    static func isolated(_ rules: String) async -> WKContentRuleList? {
        do {
            let directory = try SessionDirectory()
            defer { withExtendedLifetime(directory) {} }
            guard let store = WKContentRuleListStore(url: directory.url) else { return nil }
            return try await store.compileContentRuleList(forIdentifier: "local", encodedContentRuleList: rules)
        } catch { return nil }
    }

    private var compiling: Task<WKContentRuleList?, Never>?
    private var ready: WKContentRuleList?
    private let compile: () async throws -> WKContentRuleList?

    /// Creates a shared compiler or a delayed, controlled alternative.
    ///
    /// - Parameter compile: The operation that creates the rule list.
    init(
        compile: @escaping () async throws -> WKContentRuleList? = {
            try await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "plume.starter.2", encodedContentRuleList: StarterRules.source)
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
