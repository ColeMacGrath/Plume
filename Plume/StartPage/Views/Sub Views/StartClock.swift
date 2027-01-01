import SwiftUI

/// The time in large, thin figures with the date below, drawn again only when the minute changes.
struct StartClock: View {
    /// The point size of the time where there is room for it.
    var size = Theme.clock
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.everyMinute) { moment in
            let now = moment.date
            VStack(spacing: Theme.status) {
                Text(now, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                    .font(.system(size: size, weight: .thin))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(still ? .identity : .numericText())
                    .animation(still ? nil : .smooth(duration: Theme.slide), value: now)
                    // The figures leave out morning or afternoon, so VoiceOver says it.
                    .accessibilityLabel(Text(now, format: .dateTime.hour().minute()))
                    .accessibilityIdentifier("startTime")
                Text(now, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(Theme.date)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityIdentifier("startDate")
            }
        }
    }
}

#if DEBUG
    #Preview { StartClock().padding(Theme.outer) }
#endif
