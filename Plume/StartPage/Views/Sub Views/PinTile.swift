import SwiftUI

/// One accessible pin with its open indicator and bounded site image.
struct PinTile: View {
    /// A single, sanitized shelf item.
    let pin: ShelfPin
    /// Current side length in points.
    let side: CGFloat
    /// Half the gap on each side belongs to this button.
    let hitMargin: CGFloat
    /// Whether keyboard activation will open this tile.
    let focused: Bool
    /// Selects the original tab.
    let select: (UUID) -> Void
    /// The configured icon and plate dimensions.
    var tuning = ShelfTuning.compact
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        Button {
            select(pin.id)
        } label: {
            Group {
                if let image = pin.image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .padding(tuning.imageInset(for: side))
                } else if let example = pin.example {
                    Image(systemName: example.symbol)
                        .foregroundStyle(pin.color)
                } else {
                    Text(verbatim: pin.initial).lineLimit(1)
                        .foregroundStyle(theme.ink)
                }
            }
            .font(.system(size: 25 * side / ShelfTuning.compact.rest, weight: .semibold, design: .rounded))
            .frame(width: side, height: side)
            .padding(Theme.compact)
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cardRadius)
                    .strokeBorder(focused ? theme.ink : .clear, lineWidth: Theme.hair)
                    .padding(Theme.compact)
            }
            .frame(height: tuning.plateHeight)
            .overlay(alignment: .bottom) {
                if pin.open {
                    Circle().fill(theme.ink).frame(width: Theme.status, height: Theme.status)
                        .padding(.bottom, Theme.hair)
                }
            }
            .padding(.horizontal, max(0, hitMargin - Theme.compact))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: pin.name))
        .accessibilityValue(pin.open ? Text("Open") : Text("Closed"))
        .accessibilityAddTraits(focused ? .isSelected : [])
        .accessibilityHint(Text(verbatim: pin.site))
    }
}
