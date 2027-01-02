import SwiftUI

/// The shared space swatches and the system’s opaque color well.
struct SpacePalette: View {
    /// The editor’s draft, applied to the directory only on Save.
    @Binding var tint: SpaceTint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
        private let side: CGFloat = Theme.row
        private let columns = 10
    #else
        private let side: CGFloat = 44
        private let columns = 5
    #endif

    var body: some View {
        let swatch = GridItem(.flexible(minimum: side, maximum: side * 1.6), spacing: Theme.compact)
        LazyVGrid(columns: Array(repeating: swatch, count: columns), spacing: Theme.gap) {
            ForEach(SpaceTint.allCases, id: \.self) { item in
                Button {
                    tint = item
                } label: {
                    Circle().fill(item.color)
                        .frame(width: side - 4, height: side - 4)
                        .overlay {
                            if item == tint {
                                Image(systemName: "checkmark").foregroundStyle(.white).bold()
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .frame(width: side, height: side)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(item == tint ? .isSelected : [])
                .help(Text(item.title))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Color")
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: tint)
        ColorPicker("Custom color", selection: $tint.selection, supportsOpacity: false)
            .accessibilityIdentifier("spaceColor")
    }
}

extension SpaceTint {
    fileprivate var selection: Color {
        get { color }
        set {
            let value = newValue.resolve(in: EnvironmentValues())
            self = SpaceTint(red: value.red, green: value.green, blue: value.blue)
        }
    }
}

#if DEBUG
    #Preview {
        @Previewable @State var tint = SpaceTint.lagoon
        VStack { SpacePalette(tint: $tint) }.padding()
    }
#endif
