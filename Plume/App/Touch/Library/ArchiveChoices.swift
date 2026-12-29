import SwiftUI

/// The days after which a sleeping tab moves to the archive.
struct ArchiveChoices: View {
    var body: some View {
        Text("Never").tag(0)
        ForEach([7, 14, 30, 90], id: \.self) { days in Text("\(days) days").tag(days) }
    }
}

#if DEBUG
    #Preview {
        @Previewable @State var days = 0
        Picker("Archive sleeping tabs after", selection: $days) { ArchiveChoices() }
    }
#endif
