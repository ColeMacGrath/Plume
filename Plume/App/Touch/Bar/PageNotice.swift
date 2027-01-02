import SwiftUI

/// Says above the address why a page can’t use the camera, the microphone or the location, or that its connection is open.
///
/// ``BrowsingNotice`` decides when, like on the Mac.
struct PageNotice: View {
    /// The window.
    let stage: Stage

    var body: some View {
        let tab = stage.browser.tab
        Color.clear
            .allowsHitTesting(false)
            .modifier(
                BrowsingNotice(
                    page: tab.page, visible: !stage.coversDownload && tab.browser?.phase == .ready,
                    safeBrowsing: false, stage: stage))
    }
}

extension Stage {
    /// The room that calls, and in the Mac style short messages, take on the line above the address.
    var callsHeight: CGFloat {
        let calls = CGFloat(browser.tabs.calls.count { !$0.hidesCall && $0.secureSite != nil }) * (44 + 8)
        let message: CGFloat = isMac && (browser.closed != nil || toast != nil) ? 48 + 8 : 0
        return max(message, calls)
    }

    /// Where the notice may stand: above every call, and never under the status bar.
    var noticePlace: CGRect {
        let line = callPlace, top = max(window.insets.top, 12)
        return CGRect(x: line.minX, y: top, width: line.width, height: max(0, line.maxY - callsHeight - top))
    }
}

#if DEBUG
    #Preview {
        TouchPreview { PageNotice(stage: $0) }
    }
#endif
