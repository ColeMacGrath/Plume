import SwiftUI
import Testing

@testable import Plume

/// Reference checks against the exact sRGB colors rendered by the system.
@MainActor struct ThemeTests {
    private func luminance(_ color: Color) -> Double {
        let value = color.resolve(in: EnvironmentValues())
        return 0.2126 * Double(value.linearRed) + 0.7152 * Double(value.linearGreen) + 0.0722 * Double(value.linearBlue)
    }

    @Test(arguments: [true, false], [true, false])
    func `Question text and symbols retain contrast on an opaque surface`(dark: Bool, increased: Bool) {
        let theme = Theme(dark: dark, increased: increased)
        for surface in [theme.surface, theme.field] {
            let background = luminance(surface)
            #expect(surface.resolve(in: EnvironmentValues()).opacity == 1)
            for ink in [theme.ink, theme.muted, theme.inactive, theme.accent] {
                let alpha = Double(ink.resolve(in: EnvironmentValues()).opacity)
                let foreground = luminance(ink) * alpha + background * (1 - alpha)
                let contrast = (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05)
                #expect(contrast >= 4.5)
            }
        }
    }

    @Test(arguments: [true, false])
    func `Sidebar glass uses the surface color and keeps the fallback opaque`(dark: Bool) {
        let environment = EnvironmentValues()
        let theme = Theme(dark: dark)
        let tint = theme.tint.resolve(in: environment)
        let surface = theme.surface.resolve(in: environment)
        #expect(abs(tint.red - Float(dark ? 17 : 246) / 255) < 0.001)
        #expect(abs(tint.green - Float(dark ? 23 : 249) / 255) < 0.001)
        #expect(abs(tint.blue - Float(dark ? 30 : 249) / 255) < 0.001)
        #expect(abs(tint.opacity - (dark ? 0.66 : 0.64)) < 0.001)
        #expect(surface.opacity == 1)
        #expect(surface.red == tint.red && surface.green == tint.green && surface.blue == tint.blue)
    }

    @Test func `A question and its margins fit beside the sidebar at minimum width`() {
        #expect(Theme.minimum.width - Theme.sidebar >= Theme.question + 2 * Theme.indent)
        #expect(Theme.shieldDelay >= .seconds(Theme.fade))
        #expect(Theme.shieldDelay >= .seconds(Theme.questionFade))
    }
}
