#if DEBUG
    import SwiftUI

    /// A replayable selection of native browser states isolated from actual sessions.
    struct TestScreens: View {
        @State private var screen: SampleScreen
        @State private var appearance: ColorScheme
        @State private var replay = 0

        /// Creates the gallery with an initial example and appearance.
        ///
        /// - Parameters:
        ///   - initial: The screen to load.
        ///   - appearance: The appearance for this window only.
        init(initial: SampleScreen = .offline, appearance: ColorScheme = .light) {
            _screen = State(initialValue: initial)
            _appearance = State(initialValue: appearance)
        }

        var body: some View {
            VStack(spacing: 0) {
                HStack {
                    Picker("Screen", selection: $screen) {
                        ForEach(SampleScreen.allCases, id: \.self) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .accessibilityRepresentation {
                        Picker("Screen", selection: $screen) {
                            ForEach(SampleScreen.allCases, id: \.self) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .pickerStyle(.radioGroup)
                    }
                    .accessibilityIdentifier("sampleScreen")
                    Spacer()
                    Picker("Appearance", selection: $appearance) {
                        Text("Light").tag(ColorScheme.light)
                        Text("Dark").tag(ColorScheme.dark)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                    Button("Replay", systemImage: "arrow.clockwise") { replay += 1 }
                }
                .padding(Theme.space)
                Divider()
                SampleDocument(screen: screen)
                    .id(screen).id(replay)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                Divider()
                Label("Offline simulation", systemImage: "network.slash")
                    .font(.caption)
                    .padding(Theme.gap)
            }
            .frame(minWidth: Theme.minimum.width, minHeight: Theme.minimum.height)
            .preferredColorScheme(appearance)
        }
    }

    #Preview { TestScreens() }
    #Preview("Long message") { TestScreens(initial: .long, appearance: .dark) }
    #Preview("Empty") { TestScreens(initial: .empty) }
#endif
