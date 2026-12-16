import SwiftUI

/// The panel with the numbers to tune.
struct GenieControls: View {
    /// The experiment it changes.
    @Bindable var model: GenieModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: "The genie").font(.title2.bold()).padding(.top, 44)
            GenieSlider(title: "Time", value: $model.tuning.milliseconds, range: 200...1200, step: 10, unit: "ms")
            GenieSlider(title: "Bend", value: $model.tuning.bend, range: 0...2, step: 0.05, unit: "")
            GenieSlider(title: "Spring", value: $model.tuning.bounce, range: 0...1, step: 0.05, unit: "")
            GenieSlider(title: "Slow motion", value: $model.tuning.slowness, range: 1...10, step: 1, unit: "×")
            Divider()
            GenieSlider(title: "One moment", value: $model.heldMoment, range: 0...1, step: 0.01, unit: "")
                .disabled(model.phase == .open || model.phase == .leaving || model.phase == .revealing)
            HStack {
                Button {
                    model.letGo()
                } label: {
                    Text(verbatim: "Continue")
                }
                .disabled(model.phase != .opening || model.isMoving)
                // Escape turns the sheet around too, at any moment.
                Button {
                    model.close()
                } label: {
                    Text(verbatim: "Back")
                }
                .keyboardShortcut(.cancelAction)
                .disabled(model.phase == .start || model.phase == .leaving || model.phase == .closing)
            }
            Divider()
            Toggle(isOn: $model.isCalm) { Text(verbatim: "Reduce Motion") }
            Toggle(isOn: $model.isSlow) { Text(verbatim: "Pages load slowly") }
            Button {
                model.forget()
            } label: {
                Text(verbatim: "Forget the picture")
            }
            .disabled(model.picture == nil)
            Button {
                model.tuning = GenieTuning()
            } label: {
                Text(verbatim: "Approved numbers")
            }
            Spacer()
            Text(verbatim: model.note).font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(.background)
    }
}

/// A slider with its name and value above it.
struct GenieSlider: View {
    /// The name.
    let title: String
    /// The number it changes.
    @Binding var value: Double
    /// The smallest and largest number.
    let range: ClosedRange<Double>
    /// The distance between two numbers.
    let step: Double
    /// What comes after the number.
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(verbatim: title)
                Spacer()
                let formatted = value.formatted(.number.precision(.fractionLength(step < 1 ? 2 : 0)))
                Text(verbatim: unit.isEmpty ? formatted : "\(formatted) \(unit)")
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: $value[roundedTo: step], in: range) { Text(verbatim: title) }.labelsHidden()
        }
    }
}

extension Double {
    /// Accesses the number, rounding any written value to the nearest step.
    ///
    /// A slider with a step of its own draws a mark for each one, which is a hundred marks here.
    fileprivate subscript(roundedTo step: Double) -> Double {
        get { self }
        set { self = (newValue / step).rounded() * step }
    }
}
