import Foundation

/// Reads Google’s answer about installed extensions and components, once and in one way.
///
/// The answer only decides what to download or turn off. Every package is verified by itself. Nothing in the answer
/// can make Plume open another file or address, and anything unclear counts as a failure, never as good news.
nonisolated final class ChromeUpdates: NSObject, XMLParserDelegate {
    /// What the service said about one identifier.
    enum Verdict: Equatable, Sendable {
        /// An error, a contradiction or an answer without its required parts.
        case failed
        /// The installed version is the current one.
        case current
        /// This version is available.
        case offered(String)
        /// The service no longer offers it.
        case withdrawn(ChromeStore.Withdrawal)
    }

    /// The largest answer that is read.
    static let limit = 1 << 20

    private struct Entry {
        let id: String
        let status: String
        var checks: [[String: String]] = []
    }

    private var path: [String] = []
    private var entry: Entry?
    private var verdicts: [String: Verdict] = [:]

    private override init() {}

    /// Reads one verdict for each identifier the service spoke about.
    ///
    /// - Parameters:
    ///   - answer: The service’s XML.
    ///   - ids: The identifiers that were asked about. Others are ignored.
    /// - Returns: Verdicts by identifier. One the service didn’t mention is absent, and a damaged answer is empty.
    static func read(_ answer: Data, for ids: [String]) -> [String: Verdict] {
        // The service declares no document type and no entities. An answer that does isn’t the service, and the parser
        // doesn’t report every kind. Text in a wider encoding would hide the words from this search.
        guard (1...limit).contains(answer.count), !answer.contains(0), answer.range(of: Data("<!DOCTYPE".utf8)) == nil
        else { return [:] }
        let reader = ChromeUpdates()
        let parser = XMLParser(data: answer)
        parser.externalEntityResolvingPolicy = .never
        parser.shouldResolveExternalEntities = false
        // The parser doesn’t keep its delegate.
        return withExtendedLifetime(reader) {
            unsafe parser.delegate = reader
            guard parser.parse() else { return [:] }
            return reader.verdicts.filter { ids.contains($0.key) }
        }
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String]
    ) {
        path.append(elementName)
        if path == ["gupdate", "app"] {
            entry = Entry(id: attributes["appid"] ?? "", status: attributes["status"] ?? "ok")
        } else if path == ["gupdate", "app", "updatecheck"] {
            entry?.checks.append(attributes)
        }
    }

    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?
    ) {
        if path == ["gupdate", "app"], let entry {
            // Two entries for one identifier contradict each other, so neither counts.
            verdicts[entry.id] = verdicts[entry.id] == nil ? Self.verdict(entry) : .failed
            self.entry = nil
        }
        path.removeLast()
    }

    private static func verdict(_ entry: Entry) -> Verdict {
        if entry.status == "error-unknownApplication" { return .withdrawn(.removed) }
        guard entry.status == "ok", entry.checks.count == 1, let check = entry.checks.first else { return .failed }
        if check["_malware"] == "true" { return .withdrawn(.harmful) }
        if check["_policy_violation"] == "true" || check["_potentially_uws"] == "true" { return .withdrawn(.removed) }
        switch check["status"] {
        case "noupdate": return .current
        case "ok":
            guard let version = check["version"], version.count <= 64,
                version.wholeMatch(of: /[0-9]+(?:\.[0-9]+)*/) != nil
            else { return .failed }
            return .offered(version)
        default: return .failed
        }
    }
}
