import SwiftUI

/// A small drawing with a short message, for a list or panel that is empty or unavailable.
///
/// It takes the space it is offered. In a low panel only the words remain.
struct SceneMessage<Content: View>: View {
    /// The drawing above the message.
    let scene: VaneScene
    /// The localized message.
    let title: Text
    /// A longer explanation or an action.
    @ViewBuilder let content: () -> Content
    @State private var mood = SketchMood()

    /// Creates a message.
    ///
    /// - Parameters:
    ///   - title: The localized message.
    ///   - scene: The drawing above it.
    ///   - content: A longer explanation or an action.
    init(_ title: LocalizedStringResource, scene: VaneScene, @ViewBuilder content: @escaping () -> Content) {
        self.init(Text(title), scene: scene, content: content)
    }

    /// Creates a message from text that is already prepared.
    ///
    /// - Parameters:
    ///   - title: The message.
    ///   - scene: The drawing above it.
    ///   - content: A longer explanation or an action.
    init(_ title: Text, scene: VaneScene, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.scene = scene
        self.content = content
    }

    var body: some View {
        SceneLayout(drawing: Theme.sceneMessage, words: Theme.line, spacing: Theme.gap) {
            SceneDrawing(scene: scene)
            VStack(spacing: Theme.gap) {
                title.font(Theme.title).accessibilityAddTraits(.isHeader)
                content()
            }
            .fixedSize(horizontal: false, vertical: true)
            .lineLimit(nil)
            .multilineTextAlignment(.center)
        }
        .padding(Theme.space)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(mood)
    }
}

extension SceneMessage where Content == EmptyView {
    /// Creates a message without anything below it.
    ///
    /// - Parameters:
    ///   - title: The localized message.
    ///   - scene: The drawing above it.
    init(_ title: LocalizedStringResource, scene: VaneScene) { self.init(title, scene: scene) { EmptyView() } }
}

#if DEBUG
    #Preview { SceneMessage("No downloads yet.", scene: .downloads).frame(width: 420, height: 360) }
#endif
