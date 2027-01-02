#if PLUME_INSTALLER || DEBUG
    import Foundation

    /// Reads the browser’s downloaded update for the installer, which has no sandbox of its own.
    ///
    /// The browser can write to this folder. Links, pipes and shared files are refused, and every later step uses the
    /// file that was opened, whatever takes its name meanwhile.
    nonisolated struct UpdateFolder: ~Copyable {
        private let folder: Int32

        /// Opens a folder without following a link anywhere in its path.
        ///
        /// - Parameter url: The browser’s update folder.
        /// - Throws: A file error for a missing or linked folder, or one of another account.
        init(_ url: URL) throws {
            let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC
            let path = url.path(percentEncoded: false)
            let opened = unsafe Darwin.open(path.hasSuffix("/") ? String(path.dropLast()) : path, flags)
            guard opened >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
            var status = stat()
            guard unsafe fstat(opened, &status) == 0, status.st_uid == geteuid() else {
                close(opened)
                throw CocoaError(.fileReadInvalidFileName)
            }
            folder = opened
        }

        deinit { close(folder) }

        /// Opens an ordinary file of this account.
        ///
        /// - Parameters:
        ///   - name: The file’s fixed name.
        ///   - limit: The most bytes accepted.
        /// - Returns: The open file, which closes itself.
        /// - Throws: A file error for a link, pipe, folder, second name, empty file or one over the limit.
        func open(_ name: String, limit: Int) throws -> FileHandle {
            // Opening a pipe would otherwise wait until something writes to it.
            let file = unsafe openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard file >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
            let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
            var status = stat()
            guard unsafe fstat(file, &status) == 0, status.st_mode & S_IFMT == S_IFREG, status.st_uid == geteuid(),
                status.st_nlink == 1, status.st_size > 0, status.st_size <= limit
            else { throw CocoaError(.fileReadInvalidFileName) }
            return handle
        }

        /// Consumes a bounded, one-use preference.
        ///
        /// - Parameter update: The release verified by the installer.
        /// - Returns: True only for a recent request matching this archive.
        func wantsRestart(for update: UpdateManifest) -> Bool {
            guard let file = try? open("restart.json", limit: 256) else { return false }
            defer { remove("restart.json", file) }
            guard let bytes = try? file.read(upToCount: 257), bytes.count <= 256,
                let request = try? JSONDecoder().decode(UpdateManifest.Restart.self, from: bytes)
            else { return false }
            return request.matches(update, at: .now)
        }

        /// Removes a name only while it still belongs to the opened file.
        ///
        /// - Parameters:
        ///   - name: The file’s fixed name.
        ///   - file: What ``open(_:limit:)`` returned for it.
        func remove(_ name: String, _ file: FileHandle) {
            var opened = stat()
            var named = stat()
            guard unsafe fstat(file.fileDescriptor, &opened) == 0,
                unsafe fstatat(folder, name, &named, AT_SYMLINK_NOFOLLOW) == 0,
                opened.st_ino == named.st_ino, opened.st_dev == named.st_dev
            else { return }
            _ = unsafe unlinkat(folder, name, 0)
        }
    }
#endif
