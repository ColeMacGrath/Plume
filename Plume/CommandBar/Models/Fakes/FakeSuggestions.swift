#if DEBUG
    import Foundation

    /// An offline source that records only synthetic request fixtures.
    actor FakeSuggestions: SearchSuggestions {
        /// Requests that would have reached the service.
        private(set) var requests: [URLRequest] = []

        /// Supplies an offline suggestion and records the exact request.
        ///
        /// - Parameter phrase: A synthetic test phrase.
        /// - Returns: A predictable continuation without any networking.
        func suggestions(for phrase: String) async -> [String] {
            guard let request = GoogleSuggestions.request(phrase) else { return [] }
            requests.append(request)
            return [phrase + " habitat"]
        }
    }
#endif
