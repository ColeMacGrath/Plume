#if PLUME_INSTALLER
    import AppKit
    import Foundation
    import Security

    /// Non-admin helper sealed into Developer ID releases that accepts no paths or commands.
    @main private enum UpdateInstaller {
        private enum Failure: Error { case invalid }

        private static let identifier = "com.moisesCordova.Plume"

        private static func validate(_ app: URL, team: String) throws -> Int {
            let rule = """
                anchor apple generic and identifier "\(identifier)" and notarized
                and certificate 1[field.1.2.840.113635.100.6.2.6] exists
                and certificate leaf[field.1.2.840.113635.100.6.1.13] exists
                and certificate leaf[subject.OU] = "\(team)"
                """
            var code: SecStaticCode?
            var requirement: SecRequirement?
            var info: CFDictionary?
            let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
            // The Security framework initializes the retained references synchronously.
            guard app.resolvingSymlinksInPath().path == app.path,
                unsafe SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
                unsafe SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
                let requirement, SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess,
                unsafe SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                    == errSecSuccess,
                let fields = info as? [String: Any],
                let rights = fields[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
                rights["com.apple.security.app-sandbox"] as? Bool == true,
                rights["com.apple.security.get-task-allow"] == nil, rights["get-task-allow"] == nil,
                rights["com.apple.security.cs.allow-jit"] == nil,
                // plume-allow: Reject updates that disable library validation.
                rights["com.apple.security.cs.disable-library-validation"] == nil,
                // plume-allow: Reject updates that allow unsigned executable memory.
                rights["com.apple.security.cs.allow-unsigned-executable-memory"] == nil,
                rights["com.apple.security.cs.allow-dyld-environment-variables"] == nil,
                rights["com.apple.security.cs.debugger"] == nil,
                rights["com.apple.security.cs.disable-executable-page-protection"] == nil,
                let state = fields[kSecCodeInfoFlags as String] as? UInt32,
                SecCodeSignatureFlags(rawValue: state).contains(.runtime),
                // The signature covers these values. The file on disk could change after the check.
                let sealed = fields[kSecCodeInfoPList as String] as? [String: Any],
                sealed["CFBundleIdentifier"] as? String == identifier,
                let version = sealed["CFBundleVersion"] as? String, let build = Int(version), build > 0
            else { throw Failure.invalid }
            return build
        }

        private static func signingTeam() throws -> String {
            var own: SecCode?
            var code: SecStaticCode?
            var info: CFDictionary?
            // These output references remain local to this synchronous call.
            guard unsafe SecCodeCopySelf([], &own) == errSecSuccess, let own,
                unsafe SecCodeCopyStaticCode(own, [], &code) == errSecSuccess, let code,
                unsafe SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                    == errSecSuccess,
                let fields = info as? [String: Any], let team = fields[kSecCodeInfoTeamIdentifier as String] as? String,
                team.utf8.count == 10, team.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) })
            else { throw Failure.invalid }
            return team
        }

        private static var running: Bool {
            !NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty
        }

        @MainActor static func main() async {
            // Register with Launch Services before waiting for the host. Otherwise the host
            // can wait for our launch acknowledgement until our own exit deadline expires.
            _ = NSApplication.shared
            do {
                for _ in 0..<60 where running { try await Task.sleep(for: .milliseconds(250)) }
                guard !running else { return }
                if let replacement = try install(), !running {
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.addsToRecentItems = false
                    _ = try await NSWorkspace.shared.openApplication(at: replacement, configuration: configuration)
                }
            } catch {
                // Preserve the installed app on all preflight or atomic replacement failures.
                exit(EXIT_FAILURE)
            }
        }

        // Only the installer derives the path, including when the browser asks to reopen.
        private static func install() throws -> URL? {
            let files = FileManager.default
            let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent()
            let parent = app.deletingLastPathComponent()
            let home = UpdateManifest.home
            guard getuid() != 0, geteuid() == getuid(), UpdateManifest.installed(app, home: home),
                files.isWritableFile(atPath: parent.path), files.isWritableFile(atPath: app.path)
            else { throw Failure.invalid }
            let team = try signingTeam()
            let current = try validate(app, team: team)
            let keys = try UpdateKeys(app: app)
            let cache = home.appending(path: "Library/Containers/\(identifier)/Data/Library/Caches/PlumeUpdate")
            let downloads = try UpdateFolder(cache)
            let feed = try downloads.open("latest.json", limit: 16384)
            let source = try downloads.open("Plume.zip", limit: 536870912)
            guard let signed = try feed.read(upToCount: 16385),
                let update = UpdateManifest.verified(signed, keys: keys, current: current)
            else { throw Failure.invalid }

            let restart = downloads.wantsRestart(for: update)
            let scratch = parent.appending(path: UpdateExchange.prefix + UUID().uuidString)
            let exchange = UpdateExchange(app: app, scratch: scratch) {
                try? validate($0, team: team)
            } isFree: {
                !running
            } swap: { first, second in
                // Both paths are on the same volume. Never remove the original to make room.
                unsafe renamex_np(first.path, second.path, UInt32(RENAME_SWAP)) == 0
            } trash: {
                unsafe try files.trashItem(at: $0, resultingItemURL: nil)
            }
            exchange.reclaim(in: parent)
            try files.createDirectory(
                at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            var isReady = false
            defer { if !isReady { try? files.removeItem(at: scratch) } }
            let copy = scratch.appending(path: UpdateExchange.archive)
            guard try update.stage(source, at: copy), regular(copy, limit: update.bytes) else { throw Failure.invalid }
            try run("/usr/bin/ditto", ["-x", "-k", copy.path, scratch.path])
            try files.removeItem(at: copy)
            let replacement = UpdateExchange.waiting(in: scratch)
            let incoming = try UpdateKeys(app: replacement)
            guard try validate(replacement, team: team) == update.build,
                update.accepts(incoming, from: keys),
                let version = update.version,
                Bundle(url: replacement)?.infoDictionary?["CFBundleShortVersionString"] as? String == version
            else { throw Failure.invalid }
            try run("/usr/sbin/spctl", ["--assess", "--type", "execute", replacement.path])
            isReady = true
            switch exchange.run(from: current, to: update.build) {
            case .installed, .kept:
                downloads.remove("Plume.zip", source)
                downloads.remove("latest.json", feed)
                guard restart, !running, try validate(app, team: team) == update.build else { return nil }
                return app
            case .restored, .refused, .uncertain: throw Failure.invalid
            }
        }

        private static func run(_ tool: String, _ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(filePath: tool)
            process.arguments = arguments
            process.environment = [:]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw Failure.invalid }
        }

        private static func regular(_ file: URL, limit: Int) -> Bool {
            guard file.resolvingSymlinksInPath().path == file.path,
                let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                values.isRegularFile == true, let size = values.fileSize
            else { return false }
            return size > 0 && size <= limit
        }
    }
#endif
