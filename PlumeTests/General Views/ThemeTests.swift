import SwiftUI
import Testing

@testable import Plume

/// Reference checks against the exact sRGB colors rendered by the system.
@MainActor struct ThemeTests {
    #if os(macOS)
        @Test func `The empty return fits inside the page shield and the lens opens continuously`() {
            #expect(Theme.questionOpen > Theme.questionClose)
            #expect(Theme.questionClose >= Theme.questionFade)
            #expect(Theme.shieldDelay >= .milliseconds(180))
            #expect(Theme.shieldDelay > .seconds(Theme.questionClose))
            let rect = CGRect(x: 0, y: 0, width: Theme.question, height: Theme.picker + Theme.outer)
            var width: CGFloat = 0
            for sample in 0...20 {
                let lens = QuestionLens(progress: CGFloat(sample) / 20, radius: Theme.cardRadius, margin: Theme.outer)
                let bounds = lens.path(in: rect).boundingRect
                #expect(bounds.width > width)
                #expect(rect.contains(bounds))
                if sample == 0 { #expect(bounds.minY == 0) }
                if sample == 20 { #expect(bounds.minY == Theme.outer && bounds.width == rect.width) }
                width = bounds.width
            }
        }
    #endif

    @Test func `Question wrapping never introduces printable punctuation`() {
        let host = String(repeating: "subdomain.", count: 16) + "birds.example:8443"
        let display = QuestionHeading.wrapped(host)
        #expect(display.contains("\u{200B}"))
        #expect(display.filter { $0 != "\u{200B}" } == host)
        #expect(QuestionHeading.wrapped("birds.example") == "birds.example")
    }

    #if os(macOS)
        @Test(arguments: [true, false], [0xffffff, 0x000000, 0xff0000, 0xffff00, 0x00ff00, 0x0000ff])
        func `Page accents keep sidebar ink readable on the reference surface`(dark: Bool, rgb: Int) throws {
            let theme = Theme(dark: dark)
            let hue = try #require(
                PageHue(
                    red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                    blue: Double(rgb & 255) / 255, alpha: 1))
            let wash = SidebarTint.color(hue, dark: dark)
            let alpha = Double(wash.resolve(in: EnvironmentValues()).opacity)
            #expect(abs(alpha - (dark ? 0.22 : 0.15)) < 0.001)
            let background = luminance(wash) * alpha + luminance(theme.surface) * (1 - alpha)
            for ink in [theme.ink, theme.muted, theme.inactive] {
                let coverage = Double(ink.resolve(in: EnvironmentValues()).opacity)
                let text = luminance(ink) * coverage + background * (1 - coverage)
                #expect((max(text, background) + 0.05) / (min(text, background) + 0.05) >= 4.5)
            }
        }
    #endif

    @Test func `Page colors reject invalid input and expire with the document`() {
        #expect(PageHue(red: .nan, green: 1, blue: 0, alpha: 1) == nil)
        #expect(PageHue(red: 0, green: -1, blue: 0, alpha: 1) == nil)
        #expect(PageHue(red: 0, green: 0, blue: 2, alpha: 1) == nil)
        #expect(PageHue(red: 0, green: 1, blue: 0, alpha: 0.2) == nil)
        let decoration = PageDecoration()
        decoration.hue = PageHue(red: 0, green: 0, blue: 1, alpha: 1)
        decoration.clear()
        #expect(decoration.hue == nil)
    }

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

    @Test func `The label of a main action is readable on its fill`() {
        #expect(1.05 / (luminance(Theme.action) + 0.05) >= 6)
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
