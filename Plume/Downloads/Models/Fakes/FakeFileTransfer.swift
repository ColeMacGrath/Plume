#if DEBUG
    import Foundation

    /// A controllable transport that cannot make a network request.
    final class FakeFileTransfer: FileTransfer {
        let source: WebAddress
        var initiated = true
        var fraction: Double? { reads += 1; return value }
        weak var observer: (any TransferObserver)?
        /// The value the next progress sample should return.
        var value: Double?
        /// How often the model read progress.
        private(set) var reads = 0
        /// The system's optional cancellation result.
        var cancellation: Data?
        /// Each restart attempt in order.
        private(set) var attempts: [Data?] = []
        /// Whether the originating page can start another attempt.
        var available = true

        /// Creates an offline transport with a checked address.
        ///
        /// - Parameter source: The simulated origin.
        init(source: WebAddress) { self.source = source }

        func pause() async -> Data? { cancellation }

        func restart(using data: Data?) async -> Bool {
            attempts.append(data)
            return available
        }
    }
#endif
