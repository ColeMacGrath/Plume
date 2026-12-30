import CoreGraphics
import Metal
import SwiftUI

/// The numbers of the game, drawn once with the system's rounded font when the game opens.
enum FlockDigits {
    /// The size of one digit in pixels.
    private static let cell = (width: 96, height: 128)
    private static let symbols = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "+", "−"]

    /// Draws ten digits, plus and minus next to each other.
    ///
    /// - Parameter device: The device that keeps the result.
    /// - Returns: A texture of about 200 KB, or nil if the system can't draw or keep it.
    static func texture(on device: any MTLDevice) -> (any MTLTexture)? {
        let width = cell.width * symbols.count
        let row = HStack(spacing: 0) {
            ForEach(symbols, id: \.self) { symbol in
                Text(verbatim: symbol)
                    .font(.system(size: 112, weight: .black, design: .rounded))
                    .frame(width: CGFloat(cell.width), height: CGFloat(cell.height))
            }
        }
        .foregroundStyle(.white)
        .background(.black)
        .environment(\.layoutDirection, .leftToRight)
        guard let image = ImageRenderer(content: row).cgImage else { return nil }
        let layout = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: width, height: cell.height, mipmapped: true)
        layout.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: layout) else { return nil }
        // Smaller copies keep distant numbers calm. The system draws each one, so no GPU pass is needed.
        for level in 0..<texture.mipmapLevelCount {
            let size = (width: max(width >> level, 1), height: max(cell.height >> level, 1))
            var pixels = [UInt8](repeating: 0, count: size.width * size.height)
            let isDrawn = pixels.withUnsafeMutableBytes { bytes in
                guard
                    let context = unsafe CGContext(
                        data: bytes.baseAddress, width: size.width, height: size.height, bitsPerComponent: 8,
                        bytesPerRow: size.width, space: CGColorSpaceCreateDeviceGray(),
                        bitmapInfo: CGImageAlphaInfo.none.rawValue)
                else { return false }
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
                guard let start = bytes.baseAddress else { return false }
                unsafe texture.replace(
                    region: MTLRegionMake2D(0, 0, size.width, size.height), mipmapLevel: level, withBytes: start,
                    bytesPerRow: size.width)
                return true
            }
            guard isDrawn else { return nil }
        }
        return texture
    }
}
