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

/// Restricts sync to one owner's private CloudKit database.
final class CloudService: SyncService {
    private lazy var container = CKContainer(identifier: "iCloud.com.moisesCordova.Plume")
    private lazy var database = container.privateCloudDatabase
    private let zone = CKRecordZone(zoneName: "PlumeSync")
    private var current: CKRecord?

    func account() async throws -> String {
        guard try await container.accountStatus() == .available else { throw SyncIssue.account }
        return try await container.userRecordID().recordName
    }

    func fetch(first: Bool) async throws -> Data? {
        current = nil
        let id = CKRecord.ID(recordName: "collection", zoneID: zone.zoneID)
        let record: CKRecord
        do {
            record = try await database.record(for: id)
        } catch let error as CKError where first && (error.code == .unknownItem || error.code == .zoneNotFound) {
            if error.code == .zoneNotFound { _ = try await database.save(zone) }
            current = CKRecord(recordType: "PlumeCollection", recordID: id)
            return nil
        }
        guard record.recordType == "PlumeCollection", record.recordChangeTag != nil,
            let bytes = record.encryptedValues["sealed"] as? Data
        else { throw SyncIssue.invalid }
        current = record
        return bytes
    }

    func save(_ bytes: Data) async throws {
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
    /// The local or remote collection changed during a transfer.
    case busy
    /// A bounded snapshot would be too large.
    case full
}
