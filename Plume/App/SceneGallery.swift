#if DEBUG
    import SwiftUI

    /// Every drawing of the default pages side by side, for reviewing them together.
    struct SceneGallery: View {
        @Environment(\.plumeTheme) private var theme

        var body: some View {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: Theme.group)], spacing: Theme.group) {
                    ForEach(VaneScene.allCases, id: \.self) { scene in
                        VStack(spacing: Theme.gap) {
                            SceneDrawing(scene: scene)
                            Text(verbatim: scene.rawValue).font(.headline)
                        }
                        .padding(Theme.space)
                        .background(theme.tileFill, in: .rect(cornerRadius: Theme.cardRadius))
                    }
                }
                .padding(Theme.outer)
            }
            .background(theme.surface)
        }
    }

    #Preview { SceneGallery() }
#endif
