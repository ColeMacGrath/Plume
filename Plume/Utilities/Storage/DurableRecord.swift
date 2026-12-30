import Foundation

/// Commits a sealed preference to disk before its receipt counts.
///
/// The system writes preferences to disk some time after Plume sets them. A power cut in between could leave an old
/// value beside the receipt of the new one, and the person would be locked out. The file here is complete before the
/// receipt names it, so the latest value can always be found again. An older one never counts.
nonisolated enum DurableRecord {
    /// The folder for committed copies.
    ///
    /// They are ciphertext, like the preferences themselves.
    private static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "Committed", directoryHint: .isDirectory)
    }

    private static func location(_ key: String) -> URL { folder.appending(path: key, directoryHint: .notDirectory) }

    /// Replaces a sealed preference.
    ///
    /// - Parameters:
    ///   - sealed: The ciphertext.
    ///   - key: The name of the preference, which is also the name of its receipt.
    ///   - defaults: The preferences to update.
    /// - Throws: A file or Keychain error. The earlier value then still counts.
    static func commit(_ sealed: Data, key: String, in defaults: UserDefaults = .standard) throws {
        try write(sealed, to: location(key))
        try DecisionReceipt.record(sealed, key: key)
        defaults.set(sealed, forKey: key)
    }

    /// Finds the last committed value.
    ///
    /// - Parameters:
    ///   - key: The name of the preference.
    ///   - limit: The largest ciphertext to accept.
    ///   - defaults: The preferences to read, and to repair when they fell behind.
    /// - Returns: The ciphertext, or nil when nothing was ever saved. A value from before receipts counts as it is.
    /// - Throws: ``LocalStorage/Failure/invalid`` when the last value is gone or replaced, or a Keychain error.
    static func current(_ key: String, limit: Int, in defaults: UserDefaults = .standard) throws -> Data? {
        let stored = defaults.object(forKey: key)
        let bytes = (stored as? Data).flatMap { (28...limit).contains($0.count) ? $0 : nil }
        guard try DecisionReceipt.exists(key) else {
            guard stored == nil || bytes != nil else { throw LocalStorage.Failure.invalid }
            return bytes
        }
        if let bytes, try DecisionReceipt.matches(bytes, key: key) { return bytes }
        // A receipt of an earlier version can name the empty value that its first save replaced.
        if stored == nil, try DecisionReceipt.matches(Data(), key: key) { return nil }
        guard let copy = read(location(key), limit: limit), try DecisionReceipt.matches(copy, key: key) else {
            throw LocalStorage.Failure.invalid
        }
        defaults.set(copy, forKey: key)
        return copy
    }

    /// Forgets a preference together with its receipt and its committed copy.
    ///
    /// - Parameters:
    ///   - key: The name of the preference.
    ///   - defaults: The preferences to change.
    /// - Throws: A file or Keychain error. Whatever is left can’t count as a value.
    static func remove(_ key: String, in defaults: UserDefaults = .standard) throws {
        defaults.removeObject(forKey: key)
        do { try FileManager.default.removeItem(at: location(key)) } catch CocoaError.fileNoSuchFile {}
        try DecisionReceipt.remove(key)
    }

    private static func read(_ file: URL, limit: Int) -> Data? {
        let descriptor = unsafe open(file.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        // A copy that can’t be read is as good as none, because the receipt decides.
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
        return data
    }

    /// Writes a complete file and waits until the disk has it, under a name that never holds half of it.
    ///
    /// - Parameters:
    ///   - data: The whole content.
    ///   - file: The file to replace. Its folder is made when it’s missing.
    /// - Throws: A file error. The earlier file then stays as it was.
    static func write(_ data: Data, to file: URL) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = folder.appending(path: UUID().uuidString, directoryHint: .notDirectory)
        let descriptor = unsafe open(
            staging.path(percentEncoded: false), O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw LocalStorage.Failure.invalid }
        do {
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            guard unsafe rename(staging.path(percentEncoded: false), file.path(percentEncoded: false)) == 0 else {
                throw LocalStorage.Failure.invalid
            }
        } catch {
            // Only Plume’s own unfinished copy goes.
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        let parent = unsafe open(folder.path(percentEncoded: false), O_RDONLY | O_CLOEXEC)
        guard parent >= 0 else { throw LocalStorage.Failure.invalid }
        try FileHandle(fileDescriptor: parent, closeOnDealloc: true).synchronize()
    }
}
