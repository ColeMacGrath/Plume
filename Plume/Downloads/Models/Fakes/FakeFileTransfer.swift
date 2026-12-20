#if DEBUG
    import Foundation

    /// A controllable transport that cannot make a network request.
    final class FakeFileTransfer: FileTransfer {
        let source: WebAddress
        var initiated = true
        var fraction: Double? { reads += 1; return value }
        weak var observer: (any TransferObserver)?
        var supportsRestart = true
        /// Whether this transport can pause the attempt.
        var supportsPause = true
        /// Whether a separate simulated download can be started.
        var canDownloadAgain = true
        /// Suspends a pause before returning its resume data.
        var beforePause: (() async -> Void)?
        /// Suspends a restart before returning whether it was accepted.
        var beforeRestart: (() async -> Void)?
        /// Suspends a fresh separate download before sending it to the receiver.
        var beforeDownloadAgain: (() async -> Void)?
        /// Whether the fresh separate download succeeds.
        var againSucceeds = true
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

        func pause() async -> Data? {
            await beforePause?()
            return cancellation
        }

        func cancel() async -> Bool {
            await beforeCancel?()
            return cancelled
        }

        func restart(using data: Data?) async -> Bool {
            attempts.append(data)
            await beforeRestart?()
            return available
        }

        func downloadAgain(into receiver: any TransferReceiver) async -> Bool {
            await beforeDownloadAgain?()
            guard canDownloadAgain, againSucceeds else { return false }
            receiver.receive(FakeFileTransfer(source: source))
            return true
        }
    }
#endif
