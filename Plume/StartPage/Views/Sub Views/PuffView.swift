import SwiftUI

/// A removed pin turning into a cloud.
struct PuffView: View {
    /// The pin that was let go.
    let farewell: ShelfFarewell
    /// The sizes from Settings.
    let tuning: ShelfTuning
    /// Removes this view when nothing is left to draw.
    let finish: () -> Void

    var body: some View {
        PuffCloud(start: farewell.start, radius: tuning.largest * 0.94, finish: finish) {
            PinTile(
                pin: farewell.pin, side: tuning.largest, hitMargin: 0, focused: false, select: { _ in }, tuning: tuning)
        }
        .position(farewell.center)
    }

    /// Compiles the cloud before the first one is needed, so it starts without a pause.
    static func prepare() async { await PuffShader.prepare() }
}
