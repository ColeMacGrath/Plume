import Observation
import WebKit

/// Moves a playing video into the system’s picture in picture on iPhone and iPad.
///
/// WebKit already draws the full-screen player and its controls here, so Plume adds only the way into the small window.
@Observable final class VideoPresentation {
    /// Whether Plume covers the page with its own video controls, which it never does here.
    let presenting = false
    /// The site of a window that Plume floats itself, which it never does here.
    let floatingSite: String? = nil
    /// Whether the last request found no playing video.
    private(set) var unavailable = false
    @ObservationIgnored private weak var page: WKWebView?
    @ObservationIgnored private var request: Task<Void, Never>?

    /// Connects the command to its page.
    ///
    /// - Parameter view: The web view owned by the tab.
    func attach(_ view: WKWebView) { page = view }

    /// Asks the largest playing video to continue in the system’s small window.
    func begin() {
        guard request == nil, let page, FrontWindow.holds(page), !page.isLoading else { return }
        unavailable = false
        request = Task { [weak self, weak page] in
            let started = try? await page?.callAsyncJavaScript(Self.float, contentWorld: .defaultClient)
            guard !Task.isCancelled, let self else { return }
            request = nil
            unavailable = started as? Bool != true
        }
    }

    /// Drops a request that has not finished.
    func end() {
        unavailable = false
        request?.cancel()
        request = nil
    }

    private static let float = """
        let best = null, area = 0;
        const videos = document.getElementsByTagName('video');
        for (let i = 0; i < Math.min(100, videos.length); i++) {
            const v = videos[i], box = v.getBoundingClientRect(), size = box.width * box.height;
            if (v.paused || v.ended || !v.videoWidth || v.disablePictureInPicture || size <= area) continue;
            best = v; area = size;
        }
        if (!best) return false;
        await best.requestPictureInPicture();
        return true;
        """
}
