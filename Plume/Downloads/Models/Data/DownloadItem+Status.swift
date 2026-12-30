import SwiftUI

extension DownloadItem.Setback {
    /// What happened to the file, in the words of the list.
    var words: LocalizedStringKey {
        switch self {
        #if os(iOS)
            case .kept: "Couldn’t save to Files. Plume kept the file here."
        #else
            case .kept: "Couldn’t save to the chosen folder. Plume kept the file."
        #endif
        case .displaced: "Couldn’t save to the chosen place. Plume kept this file and the earlier one."
        }
    }
}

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
