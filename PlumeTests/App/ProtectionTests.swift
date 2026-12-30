import Foundation
import MachO
import Security
import Testing
import os

@testable import Plume

/// Reads the protections from the running app and from its signature, so a setting that stops reaching the build is caught here.
struct ProtectionTests {
    @Test func `The tests run inside Plume Debug, never inside the real app`() throws {
        let identifier = try #require(Bundle.main.bundleIdentifier)
        #expect(identifier.hasSuffix(".debug"))
    }

    #if os(macOS)
        @Test func `Plume Debug keeps its data in its own container`() throws {
            let identifier = try #require(Bundle.main.bundleIdentifier)
            let home = URL.homeDirectory.standardizedFileURL.pathComponents
            #expect(home.suffix(4) == ["Library", "Containers", identifier, "Data"])
        }
    #endif

    #if os(iOS)
        /// The app finds the helper only by its own identifier, and a missing helper leaves every website picture out.
        @Test func `The picture helper names this app as its host`() {
            #expect(ImageHelper.answersToThisApp)
        }
    #endif

    #if !PLUME_STORE
        /// Copies with different identifiers can't open each other's key without a macOS password prompt, which stalls tests.
        @Test func `Each Debug copy keeps its own Chromium key and profiles`() throws {
            let identifier = try #require(Bundle.main.bundleIdentifier)
            let engine = try #require(
                Bundle(
                    url: Bundle.main.bundleURL.appending(
                        path: "Contents/XPCServices/PlumeEngine.xpc/Contents/Helpers/Plume Engine.app")))
            let suffix = try #require(engine.object(forInfoDictionaryKey: "PlumeBuildSuffix") as? String)
            #expect(suffix.hasSuffix(".debug"))
            #expect(identifier.hasSuffix(suffix))
            let key = engine.object(forInfoDictionaryKey: "PlumeKeychainService") as? String
            #expect(key == "Plume Debug\(suffix) Engine Storage Key")
        }
    #endif

    #if !targetEnvironment(simulator)
        /// The simulator runs apps without a sandbox, so this would leave a file behind there.
        @Test func `The sandbox refuses to write outside the container`() throws {
            // Both folders exist, so only the sandbox can be the reason for the refusal.
            #if os(macOS)
                let folder = URL(filePath: "/Users/Shared")
            #else
                let folder = URL.homeDirectory.deletingLastPathComponent()
            #endif
            let outside = folder.appending(path: UUID().uuidString)
            let error = #expect(throws: CocoaError.self) { try Data().write(to: outside) }
            #expect(error?.code == .fileWriteNoPermission)
        }
    #endif

    #if os(macOS)
        @Test(arguments: [
            "com.apple.security.app-sandbox",
            "com.apple.security.hardened-process",
            "com.apple.security.hardened-process.checked-allocations",
            "com.apple.security.hardened-process.dyld-ro",
            "com.apple.security.hardened-process.hardened-heap",
        ])
        func `The running app has the protection`(name: String) throws {
            #expect(try entitlement(name) as? Bool == true)
        }
    #endif

    #if os(macOS)
        @Test(arguments: [
            "com.apple.security.hardened-process.enhanced-security-version-string",
            "com.apple.security.hardened-process.platform-restrictions-string",
        ])
        func `The running app uses version 2 of the protection`(name: String) throws {
            #expect(try entitlement(name) as? String == "2")
        }
    #endif

    #if os(macOS)
        @Test(arguments: [
            "com.apple.security.hardened-process.enhanced-security-version",
            "com.apple.security.hardened-process.platform-restrictions",
        ])
        func `The running app asks for version 2 the way macOS before 26.4 reads it`(name: String) throws {
            #expect(try entitlement(name) as? Int == 2)
        }
    #endif

    #if os(macOS)
        @Test func `The app has no entitlement beyond the ones it needs`() throws {
            let entitlements = try #require(signature()[kSecCodeInfoEntitlementsDict] as? NSDictionary)
            let expected: NSDictionary = [
                "com.apple.security.app-sandbox": true,
                "com.apple.security.hardened-process": true,
                "com.apple.security.hardened-process.checked-allocations": true,
                "com.apple.security.hardened-process.dyld-ro": true,
                "com.apple.security.hardened-process.enhanced-security-version": 2,
                "com.apple.security.hardened-process.enhanced-security-version-string": "2",
                "com.apple.security.hardened-process.hardened-heap": true,
                "com.apple.security.hardened-process.platform-restrictions": 2,
                "com.apple.security.hardened-process.platform-restrictions-string": "2",
                "com.apple.security.network.client": true,
                "com.apple.security.device.camera": true,
                "com.apple.security.device.audio-input": true,
                "com.apple.security.personal-information.location": true,
                "com.apple.security.files.user-selected.read-write": true,
                // Verified downloads go to the Downloads folder or a folder the person chose in Settings.
                "com.apple.security.files.downloads.read-write": true,
                "com.apple.security.files.bookmarks.app-scope": true,
                "com.apple.security.print": true,
                // Development signing adds it, so a debugger can attach. The app for daily use must not have it.
                "com.apple.security.get-task-allow": true,
                // Only the test host receives these two exceptions from Xcode. Reject any additional values.
                "com.apple.security.temporary-exception.files.absolute-path.read-only": ["/"],
                "com.apple.security.temporary-exception.mach-lookup.global-name": [
                    "com.apple.testmanagerd", "com.apple.dt.testmanagerd.runner", "com.apple.coresymbolicationd",
                ],
            ]
            #expect(entitlements == expected)
        }
    #endif

    #if os(macOS)
        @Test func `The app is signed with the Hardened Runtime`() throws {
            let flags = try #require(signature()[kSecCodeInfoFlags] as? UInt32)
            #expect(SecCodeSignatureFlags(rawValue: flags).contains(.runtime))
        }
    #endif

    #if !targetEnvironment(simulator)
        /// An entitlement only asks.
        ///
        /// This reads what the system turned on for the running app, on a Mac or a real phone.
        @Test func `The system turned on memory protection for the running app`() {
            let active = os_security_config_get()
            #expect(active.contains(.hardenedHeap))
            // GitHub’s virtual M1 doesn’t turn on read-only platform memory. Every real device must.
            #expect(active.contains(.trustedPathReadOnly) || isVirtual)
            // Tagging needs an A19 or M5 chip or later. Anything older ignores the entitlement.
            #expect(active.contains(.memoryTaggingExtension) == tagsMemory)
        }

        /// Whether this chip can check memory tags.
        private var tagsMemory: Bool { reports("hw.optional.arm.FEAT_MTE4") }

        /// Whether the system runs in a virtual machine.
        private var isVirtual: Bool { reports("kern.hv_vmm_present") }

        /// Whether the system answers yes to a question by name.
        ///
        /// An unknown name counts as no.
        private func reports(_ name: String) -> Bool {
            var value: Int32 = 0
            var size = MemoryLayout<Int32>.size
            return unsafe sysctlbyname(name, &value, &size, nil, 0) == 0 && value == 1
        }
    #endif

    @Test func `Every executable slice in Plume targets Apple silicon`() throws {
        let slices = try #require(Bundle.main.executableArchitectures)
        #expect(!slices.isEmpty)
        #expect(slices.allSatisfy { $0.int32Value == CPU_TYPE_ARM64 })
    }

    @Test func `The running app uses signed pointers`() throws {
        // While testing, other libraries load before the app, so look for the one image that is a program.
        let subtypes = (0..<_dyld_image_count()).compactMap { index -> cpu_subtype_t? in
            guard let header = unsafe _dyld_get_image_header(index), unsafe header.pointee.filetype == MH_EXECUTE else {
                return nil
            }
            return unsafe header.pointee.cpusubtype
        }
        let subtype = try #require(subtypes.first)
        #expect(subtypes.count == 1)
        // The top byte holds flags, not the variant.
        #if !targetEnvironment(simulator)
            // The simulator runs only the plain variant.
            #expect(subtype & ~cpu_subtype_t(bitPattern: CPU_SUBTYPE_MASK) == CPU_SUBTYPE_ARM64E)
        #endif
    }

    #if os(macOS)
        #if PLUME_STORE
            nonisolated private static let services = [("PlumeImages", true)]
        #else
            nonisolated private static let services = [("PlumeImages", true), ("PlumeEngine", false)]
        #endif

        /// The pictures come from websites, and the engine’s service starts the largest program that websites reach.
        @Test(arguments: services)
        func `Services that handle website data are hardened too`(name: String, sandboxed: Bool) throws {
            let service = Bundle.main.bundleURL.appending(path: "Contents/XPCServices/\(name).xpc")
            let rights = try #require(signature(of: service)[kSecCodeInfoEntitlementsDict] as? [String: Any])
            for key in ["", ".checked-allocations", ".dyld-ro", ".hardened-heap"] {
                #expect(rights["com.apple.security.hardened-process" + key] as? Bool == true)
            }
            #expect(rights["com.apple.security.hardened-process.checked-allocations.soft-mode"] == nil)
            for key in ["enhanced-security-version", "platform-restrictions"] {
                #expect(rights["com.apple.security.hardened-process." + key] as? Int == 2)
                #expect(rights["com.apple.security.hardened-process." + key + "-string"] as? String == "2")
            }
            #expect((rights["com.apple.security.app-sandbox"] as? Bool == true) == sandboxed)
            #expect(!rights.keys.contains { $0.hasPrefix("com.apple.security.cs.") })
            #expect(rights["com.apple.security.network.client"] == nil)
        }
    #endif

    #if !PLUME_STORE
        /// Chromium’s helpers link the sandbox library first, because macOS starts linked libraries in this order.
        @Test(arguments: ["", " (GPU)", " (Renderer)", " (Alerts)"])
        func `Chromium’s helpers enter the sandbox before other code runs`(role: String) throws {
            let frameworks = Bundle.main.bundleURL.appending(
                path: "Contents/XPCServices/PlumeEngine.xpc/Contents/Helpers/Plume Engine.app/Contents/Frameworks")
            let name = "Plume Engine Helper\(role)"
            let helper = try libraries(frameworks.appending(path: "\(name).app/Contents/MacOS/\(name)"))
            #expect(helper.first == "@executable_path/../../../libPlumeSandbox.dylib")
            #expect(helper.dropFirst().first?.hasSuffix("/Chromium Embedded Framework") == true)
            // Whatever this library links runs outside the sandbox.
            let sandbox = try libraries(frameworks.appending(path: "libPlumeSandbox.dylib"))
            #expect(sandbox == ["/usr/lib/libSystem.B.dylib"])
        }

        /// Returns the libraries a program or library links, in the order macOS loads them.
        private func libraries(_ file: URL) throws -> [String] {
            let data = try Data(contentsOf: file)
            func number(_ offset: Int) throws -> Int {
                try #require(offset >= 0 && offset + 4 <= data.count)
                return data[offset..<offset + 4].reversed().reduce(0) { $0 << 8 | Int($1) }
            }
            try #require(try number(0) == Int(MH_MAGIC_64))
            let kinds = [UInt32(LC_LOAD_DYLIB), UInt32(LC_LOAD_WEAK_DYLIB), UInt32(LC_REEXPORT_DYLIB)]
            var names: [String] = []
            var offset = MemoryLayout<mach_header_64>.size
            for _ in 0..<(try number(16)) {
                let size = try number(offset + 4)
                try #require(size >= 8 && offset + size <= data.count)
                if kinds.contains(UInt32(try number(offset))) {
                    let start = offset + (try number(offset + 8))
                    try #require(start < offset + size)
                    names.append(String(decoding: data[start..<offset + size].prefix { $0 != 0 }, as: UTF8.self))
                }
                offset += size
            }
            return names
        }
    #endif

    #if os(macOS)
        /// Returns the value the system holds for an entitlement of this process, or `nil` when the process doesn't have it.
        private func entitlement(_ name: String) throws -> Any? {
            let task = try #require(SecTaskCreateFromSelf(nil))
            return SecTaskCopyValueForEntitlement(task, name as CFString, nil)
        }
    #endif

    #if os(macOS)
        /// Returns what the signature of this app says on disk, including its entitlements.
        private func signature() throws -> [CFString: Any] {
            var code: SecCode?
            try #require(unsafe SecCodeCopySelf([], &code) == errSecSuccess)
            var file: SecStaticCode?
            try #require(unsafe SecCodeCopyStaticCode(#require(code), [], &file) == errSecSuccess)
            return try information(#require(file))
        }
    #endif

    #if os(macOS)
        /// Returns what the signature of a bundled service says.
        private func signature(of bundle: URL) throws -> [CFString: Any] {
            var file: SecStaticCode?
            try #require(unsafe SecStaticCodeCreateWithPath(bundle as CFURL, [], &file) == errSecSuccess)
            return try information(#require(file))
        }
    #endif

    #if os(macOS)
        private func information(_ file: SecStaticCode) throws -> [CFString: Any] {
            var information: CFDictionary?
            let flags = SecCSFlags(rawValue: kSecCSRequirementInformation)
            try #require(unsafe SecCodeCopySigningInformation(file, flags, &information) == errSecSuccess)
            return try #require(information as? [CFString: Any])
        }
    #endif
}
