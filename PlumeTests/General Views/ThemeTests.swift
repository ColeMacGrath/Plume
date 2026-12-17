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

    @Test func `A question and its margins fit beside the sidebar at minimum width`() {
        #expect(Theme.minimum.width - Theme.sidebar >= Theme.question + 2 * Theme.indent)
        #expect(Theme.shieldDelay >= .seconds(Theme.fade))
    }
}
