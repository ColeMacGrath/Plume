import SwiftUI

/// A small sheet of paper with an arrow, which stands for any file.
struct FilePaper: View {
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.gap)
        Image(systemName: "arrow.down")
            .font(.title3.weight(.bold))
            .foregroundStyle(theme.accent)
            .frame(width: Theme.file.width, height: Theme.file.height)
            .background(theme.paper, in: shape)
            .overlay { shape.strokeBorder(theme.paperEdge, lineWidth: Theme.rule) }
            .shadow(color: theme.shadow, radius: Theme.gap, y: Theme.compact)
    }
}

#if DEBUG
    #Preview { FilePaper().padding() }
#endif
