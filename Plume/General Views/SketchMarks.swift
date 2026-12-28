import SwiftUI

/// Still marks in one picture, drawn again only when their size or the appearance changes.
struct SketchMarks: View {
    /// The shapes from back to front.
    let marks: [SketchMark]
    /// The area of the drawing that fills this view.
    let bounds: CGRect
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        Canvas { context, size in
            guard bounds.width > 0 else { return }
            let scale = size.width / bounds.width
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            for mark in marks { mark.draw(in: context, theme: theme) }
        }
    }
}

#if DEBUG
    #Preview {
        let marks = Feather.marks.placed(-150, -60)
        SketchMarks(marks: marks, bounds: CGRect(x: 0, y: 0, width: 760, height: 900)).frame(width: 190, height: 225)
    }
#endif
