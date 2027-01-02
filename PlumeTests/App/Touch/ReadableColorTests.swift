import SwiftUI
import Testing
@testable import Plume

/// Measures the colors that Plume uses for words on the system’s sheets and lists.
@MainActor struct ReadableColorTests {
    /// The least contrast that text needs, from the Human Interface Guidelines.
    private let needed = 4.5

    /// The system’s surfaces, from the page to a filled row on a sheet.
    private func surfaces(_ scheme: ColorScheme) -> [Color.Resolved] {
        let grays: [Float] =
            scheme == .dark ? [0, 0x1c / 255, 0x2c / 255, 0x3a / 255] : [1, 0xf2 / 255, 0xe4 / 255]
        return grays.map { Color.Resolved(colorSpace: .sRGB, red: $0, green: $0, blue: $0) }
    }

    /// Returns the contrast of words over a surface, with their opacity.
    private func contrast(_ words: Color, over back: Color.Resolved) -> Double {
        let ink = words.resolve(in: EnvironmentValues()), alpha = ink.opacity
        let mixed = Color.Resolved(
            colorSpace: .sRGB, red: ink.red * alpha + back.red * (1 - alpha),
            green: ink.green * alpha + back.green * (1 - alpha), blue: ink.blue * alpha + back.blue * (1 - alpha))
        func light(_ color: Color.Resolved) -> Double {
            Double(0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue)
        }
        let pair = [light(mixed), light(back)].sorted()
        return (pair[1] + 0.05) / (pair[0] + 0.05)
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func `Every color of a space can be read on every surface`(scheme: ColorScheme) {
        let colors = SpaceTint.allCases.map(\.color) + [TouchSpace(privately: UUID()).color]
        #expect(colors.count == 11)
        for color in [Color.white, .black, .yellow, .cyan, .green, .blue, .red, .pink] {
            for surface in surfaces(scheme) {
                #expect(contrast(color.readable(in: scheme), over: surface) >= needed)
            }
        }
        for color in colors {
            for surface in surfaces(scheme) {
                let ratio = contrast(color.readable(in: scheme), over: surface)
                #expect(ratio >= needed, "\(color) over \(surface): \(ratio)")
            }
        }
        // The check itself can fail: the plain colors are too dark for words on a dark sheet.
        if scheme == .dark { #expect(colors.allSatisfy { contrast($0, over: surfaces(.dark)[2]) < needed }) }
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func `Muted words keep a strong contrast`(scheme: ColorScheme) {
        for increased in [false, true] {
            let words = Theme(dark: scheme == .dark, increased: increased).muted
            for surface in surfaces(scheme) { #expect(contrast(words, over: surface) >= 7) }
        }
    }
}
