import SwiftUI

/// A system popover with a single-emoji field and a small grid of system symbols.
struct SpaceIconPicker: View {
    /// The draft mark, or nil to show Plume’s usual initial and dot.
    @Binding var icon: SpaceIcon?
    /// The editor’s current color.
    let tint: SpaceTint
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var choosing = false
    @State private var emoji = ""

    private var spokenIcon: Text {
        guard let icon else { return Text("Automatic") }
        if let symbol = SpaceIcon.symbols.first(where: { $0.name == icon.symbol }) {
            return Text(symbol.title)
        }
        return Text(verbatim: icon.rawValue)
    }

    var body: some View {
        Button {
            emoji = ""
            choosing = true
        } label: {
            Label {
                Text("Space icon")
            } icon: {
                SpaceBadge(icon: icon).foregroundStyle(tint.color.readable(in: scheme))
                    .symbolEffect(.bounce, value: reduceMotion ? nil : icon)
            }
        }
        .accessibilityValue(spokenIcon)
        .accessibilityIdentifier("spaceIcon")
        .popover(isPresented: $choosing) {
            ScrollView {
                VStack(spacing: Theme.indent) {
                    HStack {
                        TextField("Enter one emoji", text: $emoji)
                            .textFieldStyle(.roundedBorder)
                            .submitLabel(.done)
                            .accessibilityIdentifier("spaceEmoji")
                            .onSubmit { if SpaceIcon.isEmoji(emoji) { select(emoji) } }
                        Button("Use emoji") { select(emoji) }
                            .buttonStyle(.bordered)
                            .controlSize(Theme.answerControl)
                            .disabled(!SpaceIcon.isEmoji(emoji))
                    }
                    if !emoji.isEmpty && !SpaceIcon.isEmoji(emoji) {
                        Text("Choose a single emoji.").font(.callout)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))]) {
                        ForEach(SpaceIcon.symbols, id: \.name) { symbol in
                            Button {
                                select(symbol.name)
                            } label: {
                                Image(systemName: symbol.name)
                                    .font(.title3)
                                    .foregroundStyle(tint.color.readable(in: scheme))
                                    .frame(width: 44, height: 44)
                                    .background(.quaternary.opacity(icon?.symbol == symbol.name ? 1 : 0), in: .circle)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(symbol.title)
                            .accessibilityIdentifier("spaceSymbol." + symbol.name)
                            .accessibilityAddTraits(icon?.symbol == symbol.name ? .isSelected : [])
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Space icon")
                    Button("Automatic") {
                        icon = nil
                        choosing = false
                    }
                    .buttonStyle(.bordered)
                    .controlSize(Theme.answerControl)
                }
                .padding(Theme.margin)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(idealWidth: 310, idealHeight: 460)
            .presentationDetents([.height(460), .large])
        }
    }

    private func select(_ value: String) {
        guard let choice = SpaceIcon(rawValue: value) else { return }
        icon = choice
        choosing = false
    }
}

#if DEBUG
    #Preview {
        @Previewable @State var icon: SpaceIcon?
        SpaceIconPicker(icon: $icon, tint: .ocean)
    }
#endif
