#if DEBUG
    import Foundation

    /// A controllable transport that cannot make a network request.
    final class FakeFileTransfer: FileTransfer {
        let source: WebAddress
        var initiated = true
        var fraction: Double? { reads += 1; return value }
        weak var observer: (any TransferObserver)?
        var supportsRestart: Bool { available }
        var receivedBytes: Int64? { sampleIncrement.map { $0 * Int64(reads) } ?? bytes }
        /// Optional bytes delivered per sample in the offline interface fixture.
        var sampleIncrement: Int64?
        /// The current simulated byte count.
        var bytes: Int64?
        /// The value the next progress sample should return.
        var value: Double?
        /// How often the model read progress.
        private(set) var reads = 0
        /// The system's optional cancellation result.
        var cancellation: Data?
        /// Suspends cancellation before the simulated transport stops.
        var beforeCancel: (() async -> Void)?
        /// Whether cancellation confirms the transport has stopped.
        var cancelled = true
        /// Each restart attempt in order.
        private(set) var attempts: [Data?] = []
        /// Whether the originating page can start another attempt.
        var available = true

        /// Creates an offline transport with a checked address.
        ///
        /// - Parameter source: The simulated origin.
        init(source: WebAddress) { self.source = source }

        func pause() async -> Data? { cancellation }

        func cancel() async -> Bool {
            await beforeCancel?()
            return cancelled
        }

        func restart(using data: Data?) async -> Bool {
            attempts.append(data)
            return available
        }
    }
#endif
