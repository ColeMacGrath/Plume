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

    #if os(macOS)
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
    #else
        /// Reads the environment from the profile that signed this copy.
        ///
        /// The App Store and TestFlight remove the profile and always use the production database. A simulator has no
        /// signed iCloud access, so sync stays off there.
        static let signed: Self? = {
            #if targetEnvironment(simulator)
                return nil
            #else
                guard let file = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") else {
                    return .production
                }
                // The property list stands as plain text inside the signed container.
                guard let data = try? Data(contentsOf: file), data.count < 1_048_576,
                    let start = data.range(of: Data("<plist".utf8)),
                    let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
                    let profile = try? PropertyListDecoder().decode(
                        Profile.self, from: data[start.lowerBound..<end.upperBound])
                else { return nil }
                return profile.rights.push == "production" ? .production : .development
            #endif
        }()

        /// The only part of a provisioning profile that matters here.
        private struct Profile: Decodable {
            struct Rights: Decodable {
                let push: String?
                enum CodingKeys: String, CodingKey { case push = "aps-environment" }
            }

            let rights: Rights
            enum CodingKeys: String, CodingKey { case rights = "Entitlements" }
        }
    #endif
}
