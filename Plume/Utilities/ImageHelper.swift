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

        private func start() async {
            defer { starting = nil }
            process = nil
            guard let point = try? await AppExtensionPoint.Monitor(appExtensionPoint: .plumeImages),
                let identity = point.identities.first
            else { return }
            process = try? await Self.launch(identity)
        }
    }
#endif
