import CoreGraphics
import Foundation
import ImageIO
import Testing
import XCUIAutomation

extension XCUIApplication {
    /// Audits what is on screen, with the same result on every display.
    ///
    /// The system's audit judges contrast from a few screen pixels. On a display without high DPI the letters are only
    /// one or two pixels wide, so those points often miss them and black text on white is reported. A contrast finding
    /// is therefore measured again from all of the element's own pixels, and only text below 4.5:1 fails. Every
    /// other finding counts as reported.
    ///
    /// - Parameters:
    ///   - types: What to check. Everything, unless a test explains why not.
    ///   - known: Text that the system itself draws below 4.5:1. It is measured like all other text and stays on record
    ///     as a known issue, never as passed.
    ///   - excuse: Returns `true` for a finding that this screen can't avoid. Write the reason beside it.
    /// - Throws: When the audit can't run. Each problem is recorded as an issue.
    @MainActor func performAccessibilityAuditAtAnyScale(
        for types: XCUIAccessibilityAuditType = .all, known: Set<String> = [],
        excusing excuse: (XCUIAccessibilityAuditIssue) -> Bool = { _ in false }
    ) throws {
        #if os(iOS)
            var isUnnamed = false
        #endif
        try withoutActuallyEscaping(excuse) { excuse in
            try performAccessibilityAudit(for: types) { issue in
                if self.isSystemContainer(issue) || excuse(issue) { return true }
                // The system's finding doesn't say which element it means.
                if issue.auditType != .contrast, let element = issue.element {
                    let place = "type \(element.elementType.rawValue) at \(element.frame)"
                    Issue.record("\(issue.compactDescription): “\(element.label)”, \(place)")
                    return true
                }
                #if os(iOS)
                    if issue.auditType == .contrast, issue.element == nil {
                        isUnnamed = true
                        return true
                    }
                #endif
                guard issue.auditType == .contrast, let element = issue.element else { return false }
                return self.measure(element, known: known)
            }
        }
        #if os(iOS)
            guard isUnnamed else { return }
            // A contrast finding without an element could be any text, so all of it is measured.
            let screen = windows.firstMatch.frame
            for text in staticTexts.allElementsBoundByIndex where text.exists && text.isEnabled {
                // A sheet leaves what lies behind it in the list.
                if screen.contains(text.frame), text.isHittable, !isCut(text.frame) { _ = measure(text, known: known) }
            }
        #endif
    }

    #if os(iOS)
        /// Whether the edge of a list or the bar above it hides part of a row.
        ///
        /// - Parameter place: The row or its text, on the screen.
        /// - Returns: True when a picture of it would show something else.
        @MainActor func isCut(_ place: CGRect) -> Bool {
            collectionViews.allElementsBoundByIndex.map(\.frame).contains { list in
                guard list.intersects(place) else { return false }
                return !list.contains(place)
                    || navigationBars.allElementsBoundByIndex.contains {
                        list.intersects($0.frame) && $0.frame.intersects(place)
                    }
            }
        }
    #endif

    /// Records an issue for an element whose text is hard to read.
    ///
    /// - Parameters:
    ///   - element: The text or control.
    ///   - known: Text that is hard to read by the system's own choice.
    /// - Returns: `false` when its picture says nothing, so that the system's finding stands.
    @MainActor private func measure(_ element: XCUIElement, known: Set<String>) -> Bool {
        // Squeezed to a line, it shows nothing.
        if element.frame.width <= 1 || element.frame.height <= 1 { return true }
        let picture = element.screenshot()
        guard let contrast = picture.textContrast else { return false }
        if contrast >= XCUIScreenshot.readableContrast { return true }
        // Say what was measured, in place of the system's finding, which has no number.
        // Plain text on the Mac has its words as its value.
        let names = [element.label, element.value as? String ?? "", element.identifier]
        let name = names.first { !$0.isEmpty } ?? "\(element.elementType) at \(element.frame)"
        let ratio = contrast.formatted(.number.precision(.fractionLength(1)))
        guard !known.contains(name) else {
            withKnownIssue("The system’s own gray") { Issue.record("“\(name)” is hard to read: \(ratio) to 1") }
            return true
        }
        Attachment.record(picture.pngRepresentation, named: "Hard to read, \(name).png")
        Issue.record("“\(name)” is hard to read: \(ratio) to 1")
        return true
    }
}

extension XCUIScreenshot {
    /// The least contrast that text needs, from the Human Interface Guidelines.
    static let readableContrast = 4.5

    /// The contrast between an element's letters and what lies behind them, or `nil` when the picture can't be read.
    var textContrast: Double? { pixels?.textContrast }

    /// The picture's colors, or `nil` when it can't be read.
    var pixels: Pixels? {
        guard let source = CGImageSourceCreateWithData(pngRepresentation as CFData, nil),
            let picture = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return Pixels(picture)
    }
}

/// The colors of a picture in sRGB, read the same way on the Mac, iPhone and iPad.
struct Pixels {
    /// How many pixels a row has.
    let width: Int
    /// How many rows there are.
    let height: Int
    private let bytes: [UInt8]

    /// Draws a picture into memory.
    ///
    /// - Parameter picture: A picture of the screen or of one element.
    init?(_ picture: CGImage) {
        width = picture.width
        height = picture.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let size = CGSize(width: width, height: height)
        let row = width * 4
        var bytes = [UInt8](repeating: 0, count: row * height)
        let drawn = bytes.withUnsafeMutableBytes { buffer in
            guard
                let context = unsafe CGContext(
                    data: buffer.baseAddress, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                    bytesPerRow: row, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            context.draw(picture, in: CGRect(origin: .zero, size: size))
            return true
        }
        guard drawn else { return nil }
        self.bytes = bytes
    }

    /// Reads one pixel, counted from the top left.
    ///
    /// - Parameters:
    ///   - x: The column.
    ///   - y: The row.
    /// - Returns: Red, green and blue from 0 to 1.
    subscript(x: Int, y: Int) -> (red: Double, green: Double, blue: Double) {
        let start = (y * width + x) * 4
        return (Double(bytes[start]) / 255, Double(bytes[start + 1]) / 255, Double(bytes[start + 2]) / 255)
    }

    /// The contrast of the text in this picture, from 1 to 21, or `nil` when the picture is too small.
    ///
    /// The most common brightness is the background. The middle one isn't: around small text without high DPI, more
    /// than half of the pixels can be the soft edges of letters. The letters are the strongest hundredth of the pixels
    /// on the side that differs most. Only a thin edge and the round corners of a button are left out, because they
    /// show what lies behind it. Words can stand close to the edge, as under a symbol.
    var textContrast: Double? {
        // What a capsule of this size covers, a little smaller.
        let rim = max(1, min(width, height) / 12)
        let radius = Double(min(width, height)) / 2 - Double(rim)
        guard (width - 2 * rim) * (height - 2 * rim) >= 60 else { return nil }
        // The brightness of each possible byte, so a large picture stays quick.
        let linear = (0...255).map { byte in
            let part = Double(byte) / 255
            return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        var levels: [Double] = []
        for y in rim..<(height - rim) {
            let fromSide = Double(rim) + radius
            let up = max(0, fromSide - Double(y) - 0.5, Double(y) + 0.5 - Double(height) + fromSide)
            let corner = Int((radius - (radius * radius - up * up).squareRoot()).rounded(.up))
            for x in (rim + corner)..<max(rim + corner, width - rim - corner) {
                let start = (y * width + x) * 4
                levels.append(
                    0.2126 * linear[Int(bytes[start])] + 0.7152 * linear[Int(bytes[start + 1])]
                        + 0.0722 * linear[Int(bytes[start + 2])])
            }
        }
        levels.sort()
        let back = Self.mostCommon(levels) + 0.05
        let edge = levels.count / 100
        return max(back / (levels[edge] + 0.05), (levels[levels.count - 1 - edge] + 0.05) / back)
    }

    /// Finds the brightness that covers the most pixels.
    ///
    /// Glass is never quite even, so neighboring steps count together.
    ///
    /// - Parameter levels: Sorted values from 0 to 1.
    /// - Returns: The middle of the fullest three of 64 steps, which are as even as the eye sees them.
    private static func mostCommon(_ levels: [Double]) -> Double {
        let steps = levels.map { Int((pow($0, 1 / 2.2) * 63).rounded()) }
        var counts = [Int](repeating: 0, count: 66)
        for step in steps { counts[step + 1] += 1 }
        let best = (1...64).max { counts[$0 - 1...$0 + 1].reduce(0, +) < counts[$1 - 1...$1 + 1].reduce(0, +) } ?? 1
        let around = zip(steps, levels).filter { abs($0.0 + 1 - best) <= 1 }.map(\.1)
        return around.isEmpty ? levels[levels.count / 2] : around[around.count / 2]
    }
}
