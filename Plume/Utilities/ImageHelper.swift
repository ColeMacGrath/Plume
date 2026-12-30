#if os(iOS)
    import ExtensionFoundation
    import Foundation
    import XPC

    nonisolated extension AppExtensionPoint {
        #if targetEnvironment(simulator)
            /// Where Plume’s own image helper attaches.
            ///
            /// The simulator can’t start a helper with the strictest protections. It ends with “Unable to set local
            /// state flag” (iOS 27.3), and every website picture would be missing there.
            @Definition static var plumeImages: AppExtensionPoint { Name("images") }
        #else
            /// Where Plume’s own image helper attaches.
            ///
            /// The system runs it with its strictest protections.
            @Definition static var plumeImages: AppExtensionPoint {
                Name("images")
                EnhancedSecurity()
            }
        #endif
    }

    /// Starts the separate process that decodes pictures from websites, and starts it again after it ends.
    ///
    /// A harmful picture can then reach neither a page nor anything Plume stores.
    @MainActor final class ImageHelper {
        /// One helper serves the whole app.
        static let shared = ImageHelper()
        private var process: AppExtensionProcess?
        private var starting: Task<Void, Never>?

        /// Opens a connection for one picture.
        ///
        /// - Returns: A session, or nil when the system can’t start the helper.
        func session() async -> XPCSession? {
            if let session = connect() { return session }
            let task = starting ?? Task { await start() }
            starting = task
            await task.value
            return connect()
        }

        private func connect() -> XPCSession? {
            guard let session = try? process?.makeXPCSession(), (try? session.activate()) != nil else { return nil }
            return session
        }

        nonisolated private static func launch(_ identity: AppExtensionIdentity) async throws
            -> sending AppExtensionProcess
        {
            try await AppExtensionProcess(
                configuration: .init(appExtensionIdentity: identity) {
                    Task { @MainActor in ImageHelper.shared.process = nil }
                })
        }

        #if DEBUG
            /// Whether the built helper names this app as its host.
            ///
            /// Apple’s binding takes only fixed names, so a copy of the project with its own identifier must change them.
            nonisolated static var answersToThisApp: Bool {
                let helper = Bundle(url: Bundle.main.bundleURL.appending(path: "Extensions/PlumeImageHelper.appex"))
                let attributes = helper?.object(forInfoDictionaryKey: "EXAppExtensionAttributes") as? [String: Any]
                guard let app = Bundle.main.bundleIdentifier else { return false }
                return attributes?["EXExtensionPointIdentifier"] as? String == app + ".images"
            }
        #endif

        private func start() async {
            #if DEBUG
                assert(Self.answersToThisApp, "Change the host names in ImageHelperExtension.swift to your identifier.")
            #endif
            defer { starting = nil }
            process = nil
            guard let point = try? await AppExtensionPoint.Monitor(appExtensionPoint: .plumeImages),
                let identity = point.identities.first
            else { return }
            process = try? await Self.launch(identity)
        }
    }
#endif
