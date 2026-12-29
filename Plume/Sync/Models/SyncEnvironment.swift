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
                guard let data = try? Data(contentsOf: file) else { return nil }
                return named(in: data)
            #endif
        }()
    #endif

    /// Finds the database that a provisioning profile stands for.
    ///
    /// Xcode signs both services for the same environment. A profile is only a list of what a signature may use, and
    /// Apple can change its format, so anything unclear means no sync instead of the wrong database.
    ///
    /// - Parameter profile: The signed container, with its property list as plain text inside.
    /// - Returns: The environment, or nil when it is missing, unknown or contradicts the allowed iCloud databases.
    static func named(in profile: Data) -> Self? {
        guard profile.count < 1_048_576, let start = profile.range(of: Data("<plist".utf8)),
            let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
            let rights = try? PropertyListDecoder().decode(
                Profile.self, from: profile[start.lowerBound..<end.upperBound]
            ).rights
        else { return nil }
        let environment: Self
        switch rights.push {
        case "development": environment = .development
        case "production": environment = .production
        default: return nil
        }
        guard let databases = rights.databases else { return environment }
        return databases.names.contains(environment.rawValue) ? environment : nil
    }

    /// The only part of a provisioning profile that matters here.
    private struct Profile: Decodable {
        struct Rights: Decodable {
            let push: String?
            let databases: Names?
            enum CodingKeys: String, CodingKey {
                case push = "aps-environment"
                case databases = "com.apple.developer.icloud-container-environment"
            }
        }

        /// One name or a list of them.
        ///
        /// Profiles use both.
        struct Names: Decodable {
            let names: [String]

            init(from decoder: any Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let name = try? value.decode(String.self) {
                    names = [name]
                } else {
                    names = try value.decode([String].self)
                }
            }
        }

        let rights: Rights
        enum CodingKeys: String, CodingKey { case rights = "Entitlements" }
    }
}
