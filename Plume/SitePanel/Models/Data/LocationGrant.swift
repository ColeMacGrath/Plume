import Foundation

/// The two location choices that may outlive a document.
nonisolated enum LocationGrant: Equatable, Codable, Sendable {
    /// A 24-hour grant starting when the person chose it.
    case day(start: Date)
    /// A grant that lasts until reset.
    case forever

    /// Returns the remaining seconds or nil for a permanent grant.
    ///
    /// - Parameter date: The current wall clock. A backwards jump before issuance expires the grant.
    /// - Returns: Zero after expiry, a positive delay while valid, or nil without a deadline.
    func remaining(at date: Date) -> TimeInterval? {
        guard case .day(let start) = self else { return nil }
        guard date >= start else { return 0 }
        return max(0, start.addingTimeInterval(86400).timeIntervalSince(date))
    }
}
