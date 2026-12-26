import SwiftUI

extension DownloadItem.Phase {
    /// The words for this state, absent while the progress or the finished file already tells it.
    var status: LocalizedStringKey? {
        switch self {
        case .running, .saved: nil
        case .pausing: "Pausing…"
        case .restarting: "Restarting…"
        case .checking: "Checking file"
        case .cancelling: "Cancelling…"
        case .cancelled: "Cancelled"
        case .paused: "Paused"
        case .failed: "Failed"
        case .previewFailed: "Preview unavailable"
        }
    }
}
