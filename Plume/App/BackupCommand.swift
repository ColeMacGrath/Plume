import AppKit
import SwiftUI

/// Runs offline backup operations separately from the browser window lifecycle.
@main enum PlumeLaunch {
    /// Opens the ordinary browser, a dedicated assistant window or one offline backup command.
    static func main() async {
        #if !DEBUG
            // Another program could start Plume with `-setting value`, which macOS puts above the saved settings.
            // Removing the domain changes nothing, but an empty one replaces it.
            UserDefaults.standard.setVolatileDomain([:], forName: UserDefaults.argumentDomain)
        #endif
        #if !PLUME_STORE
            AssistantAccess.disconnect()
        #endif
        let arguments = CommandLine.arguments.dropFirst()
        #if !PLUME_STORE
            #if DEBUG
                if arguments.contains("-uitest-assistant"), arguments.contains("-uitest-article") {
                    AssistantApp.main()
                    return
                }
            #endif
            if arguments.contains("--mcp") {
                guard arguments.count == 1, AssistantAccess.grant() != nil else {
                    try? FileHandle.standardError.write(
                        contentsOf: Data("Enable MCP in Plume Settings → General.\n".utf8))
                    exit(EXIT_FAILURE)
                }
                AssistantApp.main()
                return
            }
        #endif
        if arguments.contains("--restore-legacy-backup") {
            let message = String(localized: "Plume accepts encrypted backups only. Your files were left unchanged.")
            try? FileHandle.standardError.write(contentsOf: Data((message + "\n").utf8))
            exit(EXIT_FAILURE)
        }
        guard let option = arguments.first,
            ["--export-backup", "--restore-backup"].contains(option)
        else {
            // Enter the event loop before this task ever suspends. BrowserLaunch handles recovery.
            PlumeApp.main()
            return
        }
        do {
            guard arguments.count == 1, let bundle = Bundle.main.bundleIdentifier,
                NSRunningApplication.runningApplications(withBundleIdentifier: bundle).allSatisfy({
                    $0.isEqual(NSRunningApplication.current)
                })
            else { throw LocalStorage.Failure.occupied }
            let lock = try BackupCommand.claim()
            defer { withExtendedLifetime(lock) {} }
            let missed = try await BackupCommand.run(restore: option == "--restore-backup")
            let message =
                missed == 0
                ? String(localized: "Backup operation completed.")
                : String(
                    localized:
                        "Backup operation completed. Saved windows left out because they belong to no open space: \(missed)"
                )
            try FileHandle.standardOutput.write(contentsOf: Data((message + "\n").utf8))
        } catch {
            let message = String(
                localized: "Backup operation failed. Quit Plume and check the backup file and destination.")
            try? FileHandle.standardError.write(contentsOf: Data((message + "\n").utf8))
            exit(EXIT_FAILURE)
        }
    }
}

/// Handles a fixed local exchange file while the browser is closed.
nonisolated enum BackupCommand {
    /// Keeps a backup command apart from any other command and from an open browser.
    ///
    /// The Mac doesn’t list a command among the running apps. It releases the lock when this one ends, even after a
    /// crash.
    ///
    /// - Parameters:
    ///   - directory: The app’s support directory or a temporary test directory.
    ///   - browsing: Whether the browser asks. Several copies of it may run together, but never beside a command.
    /// - Returns: The lock, which lasts as long as this value.
    /// - Throws: ``LocalStorage/Failure/occupied`` while another command or the browser holds it, or
    ///   ``LocalStorage/Failure/invalid`` when the file can’t be opened.
    static func claim(in directory: URL = .applicationSupportDirectory, browsing: Bool = false) throws -> FileHandle {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = unsafe open(
            directory.appending(path: "Plume.backup.lock").path(percentEncoded: false),
            O_CREAT | O_RDWR | (browsing ? O_SHLOCK : O_EXLOCK) | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw errno == EWOULDBLOCK ? LocalStorage.Failure.occupied : .invalid }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    /// Lets the browser open the database once no backup command uses it.
    ///
    /// - Parameters:
    ///   - directory: The app’s support directory or a temporary test directory.
    ///   - limit: How long a running command may take.
    /// - Returns: The lock to keep while the browser is open.
    /// - Throws: ``LocalStorage/Failure`` when a command still works after the limit, or the lock can’t be opened.
    @concurrent static func enter(
        in directory: URL = .applicationSupportDirectory, waiting limit: Duration = .seconds(20)
    ) async throws -> FileHandle {
        let deadline = ContinuousClock.now + limit
        while true {
            do {
                return try claim(in: directory, browsing: true)
            } catch LocalStorage.Failure.occupied where ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// Exports only restorable windows or imports into a fresh installation.
    ///
    /// - Parameters:
    ///   - restore: Whether to initialize an empty installation.
    ///   - database: An ordinary database or an isolated test store.
    ///   - directory: The app's support directory or a temporary test directory.
    ///   - registry: The window preference key, unique in tests.
    ///   - initial: The profile preference key, unique in tests.
    /// - Returns: The number of saved windows that an export left out, because no list names them.
    /// - Throws: A file, validation or storage error.
    @discardableResult @concurrent static func run(
        restore: Bool, database: LocalStorage = LocalStorage(),
        directory: URL = .applicationSupportDirectory,
        registry: String = "regularWindowIDs", initial: String = "initialWebsiteProfile"
    ) async throws -> Int {
        let defaults = UserDefaults.standard
        let recovered = try await recover(database: database, registry: registry, initial: initial)
        if restore && recovered { return 0 }
        let file = directory.appending(path: "Plume.backup")
        if restore {
            guard defaults.object(forKey: registry) == nil, defaults.object(forKey: initial) == nil else {
                throw LocalStorage.Failure.occupied
            }
            let data = try read(file)
            _ = try await database.restoreBackup(data)
            _ = try await recover(database: database, registry: registry, initial: initial)
            return 0
        }
        let first = try await database.primarySpace(
            saved: defaults.string(forKey: initial).flatMap(UUID.init(uuidString:)))
        let windows = WindowRegistry(saved: defaults.object(forKey: registry))
        @Sendable func list(_ owner: UUID) -> WindowRegistry {
            WindowRegistry(saved: UserDefaults.standard.object(forKey: "spaceWindows." + owner.uuidString))
        }
        let data = try await database.exportBackup(windows: windows, initial: first, secondary: list)
        // Say so instead of calling a backup complete that isn’t.
        var known = windows.pendingDeletion.union(windows.available)
        if windows.isLost { known.formUnion(try await database.windows(owner: nil)) }
        for space in try await database.spaces() where space.id != first {
            let own = list(space.id)
            known.formUnion(own.pendingDeletion.union(own.available))
            if own.isLost { known.formUnion(try await database.windows(owner: space.id)) }
        }
        let missed = try await database.unlisted(known)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(data, to: file)
        return missed
    }

    /// Completes a committed import before a new browser launch or offline command.
    ///
    /// - Parameters:
    ///   - database: Ordinary local data.
    ///   - registry: The window preference key, unique in tests.
    ///   - initial: The profile preference key, unique in tests.
    /// - Returns: Whether missing registration was recovered.
    /// - Throws: A storage error or a conflict with an unrelated profile.
    @concurrent static func recover(
        database: LocalStorage, registry: String = "regularWindowIDs", initial: String = "initialWebsiteProfile"
    ) async throws -> Bool {
        let defaults = UserDefaults.standard
        let profile = defaults.string(forKey: initial)
        let windows = defaults.stringArray(forKey: registry)
        if profile != nil && windows != nil {
            try await database.acknowledgeRegistration()
            return false
        }
        guard let saved = try await database.registration() else { return false }
        guard profile == nil || profile == saved.profile.uuidString else { throw LocalStorage.Failure.occupied }
        for (owner, list) in saved.secondary {
            let key = "spaceWindows." + owner.uuidString
            let restored = list.map(\.uuidString)
            guard defaults.object(forKey: key) == nil || defaults.stringArray(forKey: key) == restored
            else { throw LocalStorage.Failure.occupied }
            defaults.set(restored, forKey: key)
        }
        if windows == nil { defaults.set(saved.windows.map(\.uuidString), forKey: registry) }
        if profile == nil { defaults.set(saved.profile.uuidString, forKey: initial) }
        return true
    }

    /// Reads a bounded regular file without accepting a symbolic link.
    ///
    /// - Parameter file: The exchange file inside Application Support.
    /// - Returns: Its untrusted bytes.
    /// - Throws: A read or validation error.
    static func read(_ file: URL) throws -> Data {
        // Validate the opened descriptor itself so a path change cannot redirect a read.
        let descriptor = unsafe open(file.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { throw LocalStorage.Failure.invalid }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard unsafe fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            info.st_size > 0, info.st_size <= LocalBackup.limit
        else { throw LocalStorage.Failure.invalid }
        let size = Int(info.st_size)
        let data = try handle.read(upToCount: size + 1)
        guard let data, data.count == size else { throw LocalStorage.Failure.invalid }
        return data
    }

    /// Publishes a complete backup without ever replacing an existing one.
    ///
    /// - Parameters:
    ///   - data: Validated contents.
    ///   - file: The fixed exchange location.
    /// - Throws: An encoding or file error.
    static func write(_ data: Data, to file: URL) throws {
        let staging = file.deletingLastPathComponent().appending(path: UUID().uuidString)
        let descriptor = unsafe open(
            staging.path(percentEncoded: false), O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw LocalStorage.Failure.invalid }
        defer { try? FileManager.default.removeItem(at: staging) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard
            unsafe renamex_np(
                staging.path(percentEncoded: false), file.path(percentEncoded: false), UInt32(RENAME_EXCL)) == 0
        else { throw LocalStorage.Failure.occupied }
    }
}
