import SwiftUI

/// The picture that a sleeping tab kept, until its page wakes.
struct SleepingPage: View {
    /// The tab.
    let tab: TouchTab

    var body: some View {
        if let record = tab.record, let picture = tab.model.sleepingPicture(record) {
            Image(uiImage: picture).resizable().scaledToFill().accessibilityHidden(true)
        }
    }
}
