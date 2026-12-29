import Foundation
import Observation

/// Notices when Plume keeps stopping while it brings back the page from last time.
///
/// It counts launches that never got through their first seconds. Leaving the app or simply staying open ends the
/// count, so quitting Plume early is never taken for a problem. One number is all it stores.
@Observable final class RestoreWatch {
    /// How many launches in a row have to end early before Plume asks.
    static let limit = 2
    /// How long the app has to run before the saved page counts as opened.
    static let settling = Duration.seconds(10)
    private static let key = "unfinishedRestores"

    /// Whether the saved page waits for the person’s decision.
    private(set) var asks: Bool
    @ObservationIgnored private var isCounting = false
    @ObservationIgnored private let defaults: UserDefaults?

    /// Reads how the last launches ended.
    ///
    /// - Parameter defaults: Where the number is stored, or `nil` to never ask.
    init(defaults: UserDefaults?) {
        self.defaults = defaults
        asks = (defaults?.integer(forKey: Self.key) ?? 0) >= Self.limit
    }

    /// Counts this launch, right before the first saved page loads.
    func begin() {
        guard !isCounting, !asks, let defaults else { return }
        isCounting = true
        defaults.set(defaults.integer(forKey: Self.key) + 1, forKey: Self.key)
    }

    /// Ends the count, because the app stayed open, the person left it or they decided.
    func settle() {
        guard isCounting || asks else { return }
        isCounting = false
        asks = false
        defaults?.removeObject(forKey: Self.key)
    }

    #if DEBUG
        /// A watch that already asks, with nothing stored.
        static var example: RestoreWatch {
            let watch = RestoreWatch(defaults: nil)
            watch.asks = true
            return watch
        }
    #endif
}
