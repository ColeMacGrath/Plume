import SwiftUI

/// A compact picker that exposes each visible space as a named, selected button.
///
/// Large directories show the active neighborhood and arrows to the other spaces.
struct SpaceDots: View {
    /// Spaces ordered by the directory.
    let spaces: [SpaceListing]
    /// The active space in this window.
    let selected: UUID
    /// Requests a switch through the directory, or nil while switching is unavailable.
    let choose: ((UUID) -> Void)?
    /// The width of each target.
    var step: CGFloat = 28
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let capacity = spaces.count > 7 ? 5 : 7
        let current = spaces.firstIndex { $0.id == selected } ?? 0
        let start = min(max(0, current - capacity / 2), max(0, spaces.count - capacity))
        let end = min(start + capacity, spaces.count)
        HStack(spacing: 0) {
            if start > 0 {
                Button("Previous space", systemImage: "chevron.backward") { choose?(spaces[start - 1].id) }
                    .labelStyle(.iconOnly)
                    .help("Previous space")
                    .frame(width: step, height: Theme.control)
            }
            ForEach(spaces[start..<end]) { space in
                let active = space.id == selected
                Button {
                    choose?(space.id)
                } label: {
                    Image(systemName: active ? "circle.fill" : "circle")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(active ? theme.ink : theme.muted)
                        .frame(width: step, height: Theme.control)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: space.name))
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("spaceDot")
                .help(Text(verbatim: space.name))
            }
            if end < spaces.count {
                Button("Next space", systemImage: "chevron.forward") { choose?(spaces[end].id) }
                    .labelStyle(.iconOnly)
                    .help("Next space")
                    .frame(width: step, height: Theme.control)
            }
        }
        .buttonStyle(.borderless)
        .disabled(choose == nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Spaces")
    }
}
