import SwiftUI

/// Coordinates the upper edge of a document and its decorative question surface.
struct QuestionStage: ViewModifier {
    /// Whether the document is currently asking for a decision.
    let asking: Bool
    @State private var placement = QuestionPlacement()
    @State private var returning: CGRect?
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityVoiceOverEnabled) private var spoken
    @Environment(\.plumeTheme) private var theme

    private var movesGlass: Bool {
        #if DEBUG
            if CommandLine.arguments.contains("-uitest-reduced-permission") { return false }
        #endif
        return active && !solid && !still && !spoken && !theme.increased
    }

    /// Replaces a dismissed question with an empty surface at the same location.
    ///
    /// - Parameter content: The document, including its separately managed input shield.
    /// - Returns: The original document with a shared coordinate space and a passive overlay.
    func body(content: Content) -> some View {
        let moving = movesGlass
        content
            .environment(asking && moving ? placement : nil)
            .overlay(alignment: .topLeading) {
                if !asking, moving, let bounds = returning {
                    QuestionGlass(closing: true) { returning = nil }
                        .frame(width: bounds.width, height: bounds.height)
                        .offset(x: bounds.minX, y: bounds.minY)
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(.named("questionDocument"))
            .onChange(of: asking) {
                returning = !asking && moving ? placement.bounds : nil
                if !asking { placement.bounds = nil }
            }
            .onChange(of: moving) {
                if !moving {
                    returning = nil
                    placement.bounds = nil
                }
            }
    }
}
