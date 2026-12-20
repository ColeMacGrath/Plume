import SwiftUI

/// Shelf tuning controls on the left and the start page with its magnifying shelf on the right.
///
/// Launch arguments:
/// - `-lab-pointer <x>`: holds the pointer at `x` inside the shelf row.
/// - `-lab-focus <index>`: focuses and magnifies the zero-based icon index with its keyboard ring.
/// - `-lab-sweep <seconds>`: sweeps a synthetic pointer across the shelf twice per second for profiling.
/// - `-lab-calm YES`: enables Reduce Motion behavior.
struct ShelfView: View {
    @State private var model = ShelfModel()
    @FocusState private var isShelfFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ShelfControls(model: model).frame(width: 248)
            ShelfStage(model: model, isShelfFocused: $isShelfFocused)
        }
        .ignoresSafeArea()
        .onChange(of: reduceMotion, initial: true) {
            model.isCalm = reduceMotion || UserDefaults.standard.bool(forKey: "lab-calm")
        }
        .task {
            let options = UserDefaults.standard
            let hasFocus = options.object(forKey: "lab-focus") != nil
            let hasPointer = options.object(forKey: "lab-pointer") != nil
            if hasFocus || hasPointer {
                // Let macOS finish initial window activation before applying synthetic focus or pointer preview state.
                guard (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
                if hasFocus {
                    isShelfFocused = true
                    model.select(options.integer(forKey: "lab-focus"))
                } else {
                    model.point(at: CGPoint(x: options.double(forKey: "lab-pointer"), y: 120))
                    isShelfFocused = false
                }
            }
            let sweepSeconds = options.double(forKey: "lab-sweep")
            if sweepSeconds > 0 {
                isShelfFocused = false
                await model.sweep(for: sweepSeconds)
            }
        }
    }
}

#Preview("Start page dark", traits: .fixedLayout(width: 1320, height: 816)) {
    ShelfView().preferredColorScheme(.dark)
}

#Preview("Start page light", traits: .fixedLayout(width: 1320, height: 816)) {
    ShelfView().preferredColorScheme(.light)
}
