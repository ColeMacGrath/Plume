import Combine
import SwiftUI

/// Today's date in the system's preferred order, updated only at day changes.
struct StartDate: View {
    @State private var today = Date.now

    var body: some View {
        Text(today, format: .dateTime.weekday(.wide).day().month(.wide))
            .font(Theme.date)
            .accessibilityIdentifier("startDate")
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                today = .now
            }
    }
}
