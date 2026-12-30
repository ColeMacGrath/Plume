// plume-allow: only UIKit prints a web view on iPhone and iPad.
import WebKit

/// The system print panel for a page on iPhone and iPad, which can also save a PDF.
enum PagePrinting {
    /// Shows the panel over the page’s window.
    ///
    /// - Parameter view: The page on screen.
    /// - Returns: False when nothing could be printed. Closing the panel counts as success.
    static func present(_ view: WKWebView) async -> Bool {
        guard UIPrintInteractionController.isPrintingAvailable else { return false }
        let controller = UIPrintInteractionController()
        let info = UIPrintInfo.printInfo()
        info.outputType = .general
        info.jobName = "Plume"
        controller.printInfo = info
        controller.printFormatter = view.viewPrintFormatter()
        return await withCheckedContinuation { answer in
            let shown = controller.present(from: view.bounds, in: view, animated: true) { _, _, error in
                answer.resume(returning: error == nil)
            }
            if !shown { answer.resume(returning: false) }
        }
    }
}
