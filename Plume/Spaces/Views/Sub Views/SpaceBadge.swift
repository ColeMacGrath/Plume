import SwiftUI

/// A decorative mark for a control that announces the full space name.
struct SpaceBadge: View {
    /// The person’s selected emoji or symbol.
    let icon: SpaceIcon?
    /// A letter on compact controls, or a colored dot in lists.
    var initial: String?

    var body: some View {
        Group {
            if let symbol = icon?.symbol {
                Image(systemName: symbol)
            } else if let text = icon?.rawValue ?? initial {
                Text(verbatim: text).lineLimit(1)
            } else {
                Image(systemName: "circle.fill")
            }
        }
        .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview { SpaceBadge(icon: SpaceIcon(rawValue: "🌿")) }
#endif
