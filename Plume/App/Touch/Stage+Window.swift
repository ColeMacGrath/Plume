import SwiftUI

extension Stage {
    /// The window changed: rotated, resized, folded or opened.
    ///
    /// Glass moves to its new place, touches end.
    func resize(to window: BarGeometry) {
        guard window != self.window, window.size.width > 0 else { return }
        // The first size is where the app opens. Nothing travels there.
        guard self.window != BarGeometry() else { return self.window = window }
        if touch != nil { fingerLost() }
        let isNewSize = window.size != self.window.size
        // The page reflows and moves by itself, which isn't reading. The bar stays until the next real scroll.
        if isNewSize { keepsBar = true; scrollRun = 0 }
        animate(Feel.page) {
            self.window = window
            if isNewSize { isBarHidden = false }
            if isMac { leaveTouchStates() }
        }
    }
}
