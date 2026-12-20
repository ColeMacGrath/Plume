import Foundation

/// A short rolling estimate using the progress loop’s existing monotonic samples.
nonisolated struct DownloadRate {
    private var history: [(bytes: Int64, at: ContinuousClock.Instant)] = []
    private var latest: Int64?
    private var rate: Int64?

    /// Updates at most once a second, averaging the last three intervals by their actual duration.
    ///
    /// - Parameters:
    ///   - bytes: The cumulative transport counter. Missing or decreasing counts reset the estimate.
    ///   - now: The time of this progress sample.
    /// - Returns: Bytes per second, or nil until the first interval completes or for an invalid counter.
    mutating func sample(_ bytes: Int64?, at now: ContinuousClock.Instant) -> Int64? {
        guard let bytes, bytes >= 0 else {
            self = Self()
            return nil
        }
        defer { latest = bytes }
        guard let last = history.last, bytes >= (latest ?? 0), now >= last.at else {
            history = [(bytes, now)]
            rate = nil
            return nil
        }
        guard last.at.duration(to: now) >= .seconds(1), let first = history.first else { return rate }
        let elapsed = first.at.duration(to: now).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        rate = Int64(exactly: (Double(bytes - first.bytes) / seconds).rounded())
        if history.count == 3 { history.removeFirst() }
        history.append((bytes, now))
        return rate
    }
}
