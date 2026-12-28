import SwiftUI

/// The floating glass: buttons, strip and the item that pops out and flies home.
struct BarView: View {
    /// The window.
    let stage: Stage

    /// Like the system’s own bars, the buttons stop growing here.
    ///
    /// They would cover the page.
    static let largest = DynamicTypeSize.xxxLarge

    private var spacing: CGFloat {
        // Until the strip is all the way in. A change on the way would tear its glass apart in one frame.
        guard stage.strip != nil else { return Feel.restSpacing }
        return stage.window.rail == nil ? Feel.openSpacing : Feel.railSpacing
    }

    var body: some View {
        GlassEffectContainer(spacing: spacing) {
            ZStack {
                Group {
                    StripPanel(stage: stage)
                    NavigationDrop(stage: stage, control: .back, symbol: "chevron.backward", title: "Back")
                    NavigationDrop(stage: stage, control: .forward, symbol: "chevron.forward", title: "Forward")
                    SpacesDrop(stage: stage)
                    TabsDrop(stage: stage)
                }
                .dynamicTypeSize(...Self.largest)
                // It limits its own words. A card inside it scrolls, so its text can grow all the way.
                MainDrop(stage: stage)
                Group {
                    StripKey(stage: stage)
                    CarryDrop(stage: stage)
                }
                .dynamicTypeSize(...Self.largest)
            }
            // By default, glass that comes or goes takes its shape from the glass beside it, and a whole card
            // flashed in the color of a small drop. Pieces still flow together while they move.
            .glassEffectTransition(.materialize)
        }
        .animation(stage.reduceMotion ? Feel.calm : Feel.drop, value: stage.geometry)
        .animation(stage.reduceMotion ? Feel.calm : Feel.drop, value: stage.label)
        .animation(stage.reduceMotion ? Feel.calm : Feel.drop, value: stage.browser.space.id)
        .sensoryFeedback(.selection, trigger: stage.ticks)
        .sensoryFeedback(.impact(weight: .medium), trigger: stage.thuds)
    }
}

extension Stage {
    /// Glass carries a little of the space's color.
    ///
    /// In Dark Mode the words are white, so the glass needs a tone of its own over a bright page.
    func glassTint(_ scheme: ColorScheme) -> Color {
        guard scheme == .dark else { return browser.space.color.opacity(0.18) }
        return Self.night.mix(with: browser.space.color, by: 0.4).opacity(0.5)
    }

    private static let night = Color(red: 0.067, green: 0.09, blue: 0.118)

    /// A button reached by a sliding finger lights up.
    func tint(_ control: BarControl, in scheme: ColorScheme) -> Color {
        over == control ? browser.space.color.opacity(0.62) : glassTint(scheme)
    }

    /// Plume's own glass tone, for places where a page behind would get in the way of reading.
    ///
    /// - Parameters:
    ///   - scheme: The appearance of the window.
    ///   - color: The color of a space. Without one it is the space on the screen.
    /// - Returns: A color for the glass.
    func readableTint(_ scheme: ColorScheme, of color: Color? = nil) -> Color {
        let base = scheme == .dark ? Self.night : Color(red: 0.965, green: 0.976, blue: 0.976)
        return base.mix(with: color ?? browser.space.color, by: 0.12).opacity(0.66)
    }
}
