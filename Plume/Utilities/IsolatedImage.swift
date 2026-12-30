import CoreGraphics
import Foundation
import Synchronization
import XPC

/// Constrains both sides of each image request independently of the decoder.
nonisolated enum IsolatedImage: String {
    case pin, packedPin, icon, preview

    /// Two pixels per point at the default shelf’s 56-point peak.
    static let iconSide = 112
    /// Covers the largest 88-point shelf picture at 2× without enlarging website icons.
    static let pinSide = 192
    /// A compressed custom picture takes at most one older display plane.
    static let pinBudget = iconSide * iconSide * 4

    /// Checks the display budget before caching, saving or sampling a raster.
    /// - Parameter image: An already decoded picture.
    /// - Returns: Whether both dimensions fit the icon budget.
    static func fitsIcon(_ image: CGImage) -> Bool {
        image.width <= iconSide && image.height <= iconSide
    }

    private var limit: Int {
        switch self {
        case .pin: 8 * 1024 * 1024
        case .packedPin: Self.pinBudget
        case .icon: 49_152
        case .preview: 524_288
        }
    }

    /// Copies only an exact, tightly packed, size-checked sRGB plane.
    /// - Parameter data: Compressed bytes without paths or browser context.
    /// - Returns: Dimensions and RGBA data, or nil if the service fails or exceeds the deadline.
    @concurrent func decode(_ data: Data) async -> (width: Int, height: Int, bytes: Data)? {
        guard !Task.isCancelled, (1...limit).contains(data.count), let session = await Self.session() else {
            return nil
        }
        return await decode(data, over: session)
    }

    /// Asks one decoder and stops waiting when the task is cancelled or time runs out.
    ///
    /// Closing a connection doesn’t end the wait for an answer that is already on its way. A helper that hangs would hold
    /// the request forever, so the wait ends here and a late answer is dropped.
    ///
    /// - Parameters:
    ///   - data: Compressed bytes within the budget of this kind.
    ///   - session: An open connection, which ends with this request.
    /// - Returns: Dimensions and RGBA data, or nil without a complete and valid answer.
    @concurrent func decode(_ data: Data, over session: XPCSession) async -> (width: Int, height: Int, bytes: Data)? {
        defer { session.cancel(reason: "Finished") }
        let wait = Wait()
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            wait.end(nil)
        }
        defer { deadline.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard wait.begin(continuation) else { return }
                let request = XPCDictionary()
                request.withUnsafeUnderlyingDictionary { dictionary in
                    unsafe xpc_dictionary_set_string(dictionary, "kind", rawValue)
                    unsafe data.withUnsafeBytes { buffer in
                        if let address = buffer.baseAddress {
                            unsafe xpc_dictionary_set_data(dictionary, "data", address, buffer.count)
                        }
                    }
                }
                session.send(message: request) { result in
                    guard case .success(let reply) = result,
                        let width: Int = reply["width"], let height: Int = reply["height"],
                        valid(width), valid(height), let pixels: xpc_object_t = reply["pixels"],
                        unsafe xpc_get_type(pixels) == XPC_TYPE_DATA,
                        xpc_data_get_length(pixels) == width * height * 4,
                        let ptr = unsafe xpc_data_get_bytes_ptr(pixels)
                    else { return wait.end(nil) }
                    wait.end((width, height, unsafe Data(bytes: ptr, count: width * height * 4)))
                }
            }
        } onCancel: {
            wait.end(nil)
        }
    }

    /// Ends one request exactly once, with whatever comes first: the answer, the deadline or a cancellation.
    private final class Wait: Sendable {
        typealias Raster = (width: Int, height: Int, bytes: Data)
        private let state = Mutex<(ended: Bool, caller: CheckedContinuation<Raster?, Never>?)>((false, nil))

        /// Keeps the caller waiting, or sends it on at once when the request already ended.
        func begin(_ caller: CheckedContinuation<Raster?, Never>) -> Bool {
            let waits = state.withLock { state in
                if !state.ended { state.caller = caller }
                return !state.ended
            }
            if !waits { caller.resume(returning: nil) }
            return waits
        }

        func end(_ raster: Raster?) {
            let caller = state.withLock { state in
                defer { state = (true, nil) }
                return state.caller
            }
            caller?.resume(returning: raster)
        }
    }

    #if os(macOS)
        private static func session() async -> XPCSession? {
            guard let host = Bundle.main.bundleIdentifier else { return nil }
            let name = host + ".Images"
            return try? XPCSession(
                xpcService: name, requirement: .isFromSameTeam(andMatchesSigningIdentifier: name))
        }
    #else
        private static func session() async -> XPCSession? { await ImageHelper.shared.session() }
    #endif

    private func valid(_ length: Int) -> Bool {
        switch self {
        case .pin, .packedPin: length == Self.pinSide
        case .icon: (1...Self.iconSide).contains(length)
        case .preview: (1...360).contains(length)
        }
    }

    /// Wraps verified raw pixels without running a file decoder in Plume.
    /// - Parameter data: A bounded icon or preview.
    /// - Returns: A display image, or nil to use the native placeholder.
    @concurrent func image(_ data: Data) async -> CGImage? {
        guard let plane = await decode(data), !Task.isCancelled,
            let provider = CGDataProvider(data: plane.bytes as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return unsafe CGImage(
            width: plane.width, height: plane.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: plane.width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
