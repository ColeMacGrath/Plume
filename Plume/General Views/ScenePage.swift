import SwiftUI

/// A page of the browser itself, with a drawing, a heading, and the explanation and actions it is given.
///
/// Every default page uses this view. Only the scene and the words differ. The page fills its area, keeps the words
/// in view and scrolls from the top when even they don’t fit.
struct ScenePage<Content: View>: View {
    /// The drawing above the heading.
    let scene: VaneScene
    /// The localized heading, which VoiceOver reads first.
    let title: LocalizedStringResource
    /// A backdrop other than the surface of the current appearance.
    var backdrop: Color?
    /// The explanation and the actions.
    ///
    /// Mark the main button with `rehearses()` to let the drawing answer it.
    @ViewBuilder let content: () -> Content
    @Environment(\.plumeTheme) private var theme
    @State private var mood = SketchMood()

    var body: some View {
        GeometryReader { window in
            ScrollView {
                SceneLayout(
                    drawing: VaneScene.space.width, words: Theme.recoveryWidth, spacing: Theme.space,
                    room: window.size.height - Theme.outer * 2
                ) {
                    SceneDrawing(scene: scene)
                    VStack(spacing: Theme.group) {
                        Text(title)
                            .font(Theme.sceneHeading)
                            .tracking(Theme.sceneTracking)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("recoveryHeading")
                        content()
                    }
                    .lineLimit(nil)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(theme.ink)
                }
                .padding(Theme.outer)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(backdrop ?? theme.surface)
        .onContinuousHover(coordinateSpace: .global) { phase in
            switch phase {
            case .active(let place): mood.pointer = place
            case .ended: mood.pointer = nil
            }
        }
        .environment(mood)
    }
}

#if DEBUG
    #Preview("Offline") {
        ScenePage(scene: .offline, title: "Not a breath of wind.") {
            Text("You’re offline. Check your internet connection, then try again.")
            Button("Try again") {}.prominent().rehearses()
        }
    }
    #Preview("Short window") {
        ScenePage(scene: .library, title: "No entries here") {}.frame(width: 760, height: 200)
    }
#endif
