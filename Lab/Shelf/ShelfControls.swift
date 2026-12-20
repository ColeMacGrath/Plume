import SwiftUI

/// Tuning panel for adjusting the shelf's magnification curve and time constants.
struct ShelfControls: View {
    /// Observable shelf state bound to the sliders and toggles.
    @Bindable var model: ShelfModel

    @Environment(\.previewSelection) private var previewSelection

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button("All Previews", systemImage: "chevron.backward") { previewSelection.wrappedValue = nil }
                    .labelStyle(.iconOnly)
                    .help("All Previews")
                    .keyboardShortcut(.cancelAction)
                Text(verbatim: "The shelf").font(.title2.bold())
            }
            .padding(.top, 44)
            ShelfSlider(title: "Largest icon", value: $model.tuning.largest, range: 62...140, step: 1, unit: "pt")
            ShelfSlider(title: "Reach", value: $model.tuning.reach, range: 76...320, step: 2, unit: "pt")
            ShelfSlider(title: "Following", value: $model.tuning.following, range: 1...120, step: 1, unit: "ms")
            ShelfSlider(title: "Growing", value: $model.tuning.growing, range: 1...240, step: 1, unit: "ms")
            Divider()
            Toggle(isOn: $model.isCalm) { Text(verbatim: "Reduce Motion") }
            Button {
                model.tuning = ShelfTuning()
            } label: {
                Text(verbatim: "Reset to Defaults")
            }
            Spacer()
            Text(
                verbatim: model.opened.map { "Opened \($0.title)" }
                    ?? "Move over the icons, or press Tab and the arrow keys."
            )
            .font(.callout)
            .foregroundStyle(.primary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(.background)
    }
}
