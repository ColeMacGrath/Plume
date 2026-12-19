import Foundation
import Security

/// The signed CloudKit database, independent of the Xcode build configuration.
nonisolated enum SyncEnvironment: String, Sendable {
    /// The database used by development builds.
    case development = "Development"
    /// The database used by direct distribution.
    case production = "Production"

    /// The original encrypted checkpoint had no environment tag.
    static let legacyKey = "sync.baseline.v1"
    /// Also authenticates the encrypted checkpoint against its environment.
    var checkpointKey: String { "sync.baseline.v2." + rawValue }
    /// Opt-in applies only to this database.
    var consentKey: String { "sync.enabled." + rawValue }
    /// Only a successful exchange in this database updates its date.
    var dateKey: String { "sync.last." + rawValue }

    /// Reads the signed iCloud environment, failing closed for unrecognized signatures.
    static var signed: Self? {
        guard let task = SecTaskCreateFromSelf(nil) else { return nil }
        func entitlement(_ name: String) -> Any? {
            SecTaskCopyValueForEntitlement(task, name as CFString, nil)
        }
        guard let services = entitlement("com.apple.developer.icloud-services") as? [String],
            services.contains("CloudKit")
        else { return nil }
        if let value = entitlement("com.apple.developer.icloud-container-environment") {
            return (value as? String).flatMap(Self.init(rawValue:))
        }
        // Xcode's development signature can omit the CloudKit environment.
        return entitlement("com.apple.developer.aps-environment") as? String == "development" ? .development : nil
    }
}
