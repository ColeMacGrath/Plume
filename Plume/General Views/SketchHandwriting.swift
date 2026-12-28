import SwiftUI

/// Lines that are written one after another when the page appears.
struct SketchHandwriting: View {
    /// The lines in writing order.
    ///
    /// Only their outline and width count.
    let marks: [SketchMark]
    /// The wait before the first line.
    let delay: Double
    /// The area of the drawing that fills this view.
    let bounds: CGRect
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isWritten = false

    var body: some View {
        ZStack {
            ForEach(marks.indices, id: \.self) { index in
                SketchStroke(mark: marks[index], bounds: bounds, progress: isWritten || isStill ? 1 : 0)
                    .animation(
                        isStill ? nil : .linear(duration: Self.length(index)).delay(start(index)), value: isWritten)
            }
        }
        .foregroundStyle(theme.ink)
        .onAppear { isWritten = true }
    }

    private static func length(_ index: Int) -> Double { index.isMultiple(of: 2) ? 0.34 : 0.18 }

    private func start(_ index: Int) -> Double {
        (0..<index).reduce(delay) { $0 + Self.length($1) + 0.02 }
    }
}

#if DEBUG
    #Preview {
        let four = SketchMark.line("0 0 m -16 34 -38 66 -60 92 c -30 88 4 88 36 90 c", .ink, width: 15)
        SketchHandwriting(marks: [four], delay: 0.2, bounds: four.bounds).frame(width: 114, height: 110).padding()
    }
#endif
