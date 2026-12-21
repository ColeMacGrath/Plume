import CloudKit
import Foundation

/// A private, account-bound record with optimistic concurrency.
protocol SyncService: AnyObject {
    /// Checks the current account without asking for an email address.
    func account() async throws -> String
    /// Reads the encrypted payload, creating the private zone only during enrollment.
    func fetch(first: Bool) async throws -> Data?
    /// Saves only against the change tag from the last fetch.
    func save(_ bytes: Data) async throws
}

/// Restricts sync to one iCloud account’s private CloudKit database.
final class CloudService: SyncService {
    private lazy var container = CKContainer(identifier: "iCloud.com.moisesCordova.Plume")
    private lazy var database = container.privateCloudDatabase
    private let zone = CKRecordZone(zoneName: "PlumeSync")
    private var current: CKRecord?

    func account() async throws -> String {
        try Task.checkCancellation()
        guard try await container.accountStatus() == .available else { throw SyncIssue.account }
        try Task.checkCancellation()
        return try await container.userRecordID().recordName
    }

    func fetch(first: Bool) async throws -> Data? {
        try Task.checkCancellation()
        current = nil
        let id = CKRecord.ID(recordName: "collection", zoneID: zone.zoneID)
        let record: CKRecord
        do {
            record = try await database.record(for: id)
        } catch let error as CKError {
            if try Self.needsZone(error, for: id, first: first) {
                try Task.checkCancellation()
                _ = try await database.save(zone)
            }
            current = CKRecord(recordType: "PlumeCollection", recordID: id)
            return nil
        }
        guard record.recordType == "PlumeCollection", record.recordChangeTag != nil,
            let bytes = record.encryptedValues["sealed"] as? Data
        else { throw SyncIssue.invalid }
        current = record
        return bytes
    }

    /// Determines whether a failed read permits a first write.
    ///
    /// - Parameters:
    ///   - error: CloudKit's direct or per-record failure.
    ///   - id: The single record requested by this operation.
    ///   - first: Whether this environment has no acknowledged collection.
    /// - Returns: True to create the zone, false to create only its missing record.
    /// - Throws: The original failure or a protective pause for previously synced or reset data.
    static func needsZone(_ error: CKError, for id: CKRecord.ID, first: Bool) throws -> Bool {
        let detail: CKError
        if error.code == .partialFailure {
            guard let failures = error.partialErrorsByItemID, failures.count == 1,
                let failure = failures[id] as? CKError
            else { throw error }
            detail = failure
        } else {
            detail = error
        }
        for cause in [error, detail] {
            if let reset = cause.userInfo[CKErrorUserDidResetEncryptedDataKey], (reset as? Bool) != false {
                throw SyncIssue.invalid
            }
        }
        guard detail.code == .zoneNotFound || detail.code == .unknownItem else { throw detail }
        guard first else { throw SyncIssue.missing }
        return detail.code == .zoneNotFound
    }

    func save(_ bytes: Data) async throws {
        try Task.checkCancellation()
        guard let record = current else { throw SyncIssue.invalid }
        record.encryptedValues["sealed"] = bytes
        defer { current = nil }
        let result = try await database.modifyRecords(
            saving: [record], deleting: [],
            savePolicy: .ifServerRecordUnchanged, atomically: true)
        guard let saved = result.saveResults[record.recordID] else { throw SyncIssue.invalid }
        _ = try saved.get()
    }
}

/// A reason to stop instead of replacing an existing collection.
enum SyncIssue: Error {
    /// The account changed or iCloud is unavailable.
    case account
    /// The version, record or local state could not be verified.
    case invalid
    /// A previously acknowledged cloud copy is absent.
    case missing
    /// A network connection is unavailable.
    case offline
    /// A transfer failed or another edit interrupted it.
    case busy
    /// A bounded snapshot would be too large.
    case full

    /// Maps known failures to safe messages without displaying server details.
    static func report(_ error: Error) -> Self {
        if let issue = error as? Self { return issue }
        guard let cloud = error as? CKError else { return .busy }
        switch cloud.code {
        case .networkUnavailable: return .offline
        case .notAuthenticated: return .account
        case .userDeletedZone, .zoneNotFound, .unknownItem: return .invalid
        default: return .busy
        }
    }
}
