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
        AssistantAccess.disconnect()
        let arguments = CommandLine.arguments.dropFirst()
        #if DEBUG
            if arguments.contains("-uitest-assistant"), arguments.contains("-uitest-article") {
                AssistantApp.main()
                return
            }
        #endif
        if arguments.contains("--mcp") {
            guard arguments.count == 1, AssistantAccess.grant() != nil else {
                try? FileHandle.standardError.write(contentsOf: Data("Enable MCP in Plume Settings → General.\n".utf8))
                exit(EXIT_FAILURE)
            }
            AssistantApp.main()
            return
        }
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
            try await BackupCommand.run(restore: option == "--restore-backup")
            let message = String(localized: "Backup operation completed.")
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
    /// Keeps a second backup command from running at the same time.
    ///
    /// The Mac doesn’t list a command among the running apps. It releases the lock when this one ends, even after a
    /// crash.
    ///
    /// - Parameter directory: The app’s support directory or a temporary test directory.
    /// - Returns: The lock, which lasts as long as this value.
    /// - Throws: ``LocalStorage/Failure/occupied`` while another command works.
    static func claim(in directory: URL = .applicationSupportDirectory) throws -> FileHandle {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = unsafe open(
            directory.appending(path: "Plume.backup.lock").path(percentEncoded: false),
            O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw LocalStorage.Failure.occupied }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    /// Exports only restorable windows or imports into a fresh installation.
    ///
    /// - Parameters:
    ///   - restore: Whether to initialize an empty installation.
    ///   - database: An ordinary database or an isolated test store.
    ///   - directory: The app's support directory or a temporary test directory.
    ///   - registry: The window preference key, unique in tests.
    ///   - initial: The profile preference key, unique in tests.
    /// - Throws: A file, validation or storage error.
    @concurrent static func run(
        restore: Bool, database: LocalStorage = LocalStorage(),
        directory: URL = .applicationSupportDirectory,
        registry: String = "regularWindowIDs", initial: String = "initialWebsiteProfile"
    ) async throws {
        let defaults = UserDefaults.standard
        let recovered = try await recover(database: database, registry: registry, initial: initial)
        if restore && recovered { return }
        let values = defaults.stringArray(forKey: registry) ?? []
        let file = directory.appending(path: "Plume.backup")
        if restore {
            guard defaults.object(forKey: registry) == nil, defaults.object(forKey: initial) == nil else {
                throw LocalStorage.Failure.occupied
            }
            let data = try read(file)
            _ = try await database.restoreBackup(data)
            _ = try await recover(database: database, registry: registry, initial: initial)
        } else {
            let ids = WindowRegistry(values).available
            let profile = defaults.string(forKey: initial).flatMap(UUID.init(uuidString:))
            let data = try await database.exportBackup(windows: ids, initial: profile) { owner in
                WindowRegistry(UserDefaults.standard.stringArray(forKey: "spaceWindows." + owner.uuidString) ?? [])
                    .available
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try write(data, to: file)
        }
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

    /// Assigns new WebKit identities so a file cannot choose an existing cookie store.
    ///
    /// - Parameter data: The bounded local file.
    /// - Returns: A snapshot with consistent, freshly generated profile references.
    /// - Throws: A validation or decoding error.
    static func freshProfiles(from data: Data) throws -> LocalBackup {
        guard data.count <= LocalBackup.limit else { throw LocalStorage.Failure.invalid }
        var backup = try JSONDecoder().decode(LocalBackup.self, from: data)
        try backup.validate()
        var mapping: [UUID: UUID] = [:]
        backup.spaces = backup.spaces.map { space in
            let id = UUID()
            mapping[space.id] = id
            return SpaceDetails(
                id: id, name: space.name, position: space.position, tint: space.tint,
                blockedScripts: space.blockedScripts)
        }
        backup.initial = backup.initial.flatMap { mapping[$0] }
        for index in backup.windows.indices {
            if let owner = backup.windows[index].owner {
                guard let fresh = mapping[owner] else { throw LocalStorage.Failure.invalid }
                backup.windows[index].owner = fresh
            }
        }
        backup.groups = try backup.groups.map { group in
            guard let id = mapping[group.space] else { throw LocalStorage.Failure.invalid }
            return LocalBackup.Group(space: id, collection: group.collection, entries: group.entries)
        }
        return backup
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
