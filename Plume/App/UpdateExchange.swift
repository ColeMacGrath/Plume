#if PLUME_INSTALLER || DEBUG
    import Foundation

    /// Puts a verified new app in the place of the running one, and takes it back if something is wrong.
    ///
    /// Every step asks again which app stands where. Nothing is deleted unless it was identified as the copy that can go.
    nonisolated struct UpdateExchange {
        /// How the exchange ended.
        enum Outcome: Equatable {
            /// The new app is in place, and the old one is in the Trash.
            case installed
            /// The new app is in place. The old one stays beside it until the next update moves it to the Trash.
            case kept
            /// The new app failed its last check, and the old one is back in place.
            case restored
            /// Nothing was exchanged.
            case refused
            /// Plume can’t tell which app stands where, so both stay.
            case uncertain
        }

        /// The app’s place.
        let app: URL
        /// The private folder beside the app that holds the new one.
        let scratch: URL
        /// The build of a completely verified app, or nil.
        let identify: (URL) -> Int?
        /// Whether no copy of the app is running.
        let isFree: () -> Bool
        /// Exchanges two apps in one step, and says whether it did.
        let swap: (URL, URL) -> Bool
        /// Moves an app to the Trash.
        let trash: (URL) throws -> Void

        /// The app that waits in a private folder.
        ///
        /// - Parameter scratch: The folder.
        /// - Returns: The place of the unpacked app.
        static func waiting(in scratch: URL) -> URL { scratch.appending(path: "Plume.app") }

        /// Exchanges the two apps.
        ///
        /// - Parameters:
        ///   - current: The build of the running app.
        ///   - next: The build of the new one.
        /// - Returns: What stands in place now, and what is left beside it.
        func run(from current: Int, to next: Int) -> Outcome {
            let replacement = Self.waiting(in: scratch)
            guard identify(app) == current, identify(replacement) == next, isFree(), swap(replacement, app) else {
                discard()
                return .refused
            }
            guard identify(app) == next else {
                // Exchange back only while the old app is still the one that waits.
                guard identify(replacement) == current, swap(replacement, app), identify(app) == current else {
                    return .uncertain
                }
                discard()
                return .restored
            }
            guard identify(replacement) == current, (try? trash(replacement)) != nil else { return .kept }
            discard()
            return .installed
        }

        private func discard() { try? FileManager.default.removeItem(at: scratch) }

        /// Moves apps that earlier updates had to leave behind to the Trash.
        ///
        /// Only a private folder of this account with the installer’s own kind of name counts, and only a Plume that
        /// passes every check again. Everything else stays where it is.
        ///
        /// - Parameter parent: The folder that holds the app.
        func reclaim(in parent: URL) {
            let files = FileManager.default
            for name in (try? files.contentsOfDirectory(atPath: parent.path)) ?? [] {
                guard name.hasPrefix(Self.prefix), UUID(uuidString: String(name.dropFirst(Self.prefix.count))) != nil
                else { continue }
                let folder = parent.appending(path: name)
                var status = stat()
                guard unsafe lstat(folder.path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR,
                    status.st_uid == geteuid(), status.st_mode & 0o077 == 0
                else { continue }
                try? files.removeItem(at: folder.appending(path: Self.archive))
                let old = Self.waiting(in: folder)
                if identify(old) != nil { try? trash(old) }
                // This removes the folder only if nothing is left in it.
                _ = unsafe rmdir(folder.path)
            }
        }

        /// The start of a private folder’s name.
        static let prefix = ".plume-"
        /// The name of the archive inside it.
        static let archive = "payload.zip"
    }
#endif
