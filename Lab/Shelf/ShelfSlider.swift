import SwiftUI

/// Displays a labeled slider and its current value in points or milliseconds.
struct ShelfSlider: View {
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
        let formatted = value.formatted(.number.precision(.fractionLength(step < 1 ? 2 : 0)))
        let reading = unit.isEmpty ? formatted : "\(formatted) \(unit)"
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: title).font(.headline)
                Spacer()
                Text(verbatim: reading).monospacedDigit()
            }
            .foregroundStyle(.primary)
            Slider(value: $value[roundedTo: step], in: range) {
                Text(verbatim: title)
            }
            .labelsHidden()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: reading))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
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
