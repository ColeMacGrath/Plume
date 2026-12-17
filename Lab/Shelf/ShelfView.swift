import SwiftUI

/// Step 1.4 window: shelf tuning controls on the left and the start page with its magnifying shelf on the right.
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

/// The start page column and backdrop hosting the magnifying shelf.
struct ShelfStage: View {
    /// State and input handler forwarded to the shelf row.
    let model: ShelfModel
    /// Focus binding forwarded to the shelf row.
    var isShelfFocused: FocusState<Bool>.Binding

    var body: some View {
        ZStack {
            GenieBackdrop()
            ZStack(alignment: .bottom) {
                GenieStartHeader().frame(maxHeight: .infinity, alignment: .top)
                ShelfRow(model: model, isFocused: isShelfFocused)
            }
            .frame(width: GenieShelf.width, height: GenieShelf.height)
        }
    }
}

/// Tuning panel for adjusting the shelf's magnification curve and time constants.
struct ShelfControls: View {
    /// Observable shelf state bound to the sliders and toggles.
    @Bindable var model: ShelfModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: "The shelf").font(.title2.bold()).padding(.top, 44)
            GenieSlider(title: "Largest icon", value: $model.tuning.largest, range: 62...140, step: 1, unit: "pt")
            GenieSlider(title: "Reach", value: $model.tuning.reach, range: 76...320, step: 2, unit: "pt")
            GenieSlider(title: "Following", value: $model.tuning.following, range: 1...120, step: 1, unit: "ms")
            GenieSlider(title: "Growing", value: $model.tuning.growing, range: 1...240, step: 1, unit: "ms")
            Divider()
            Toggle(isOn: $model.isCalm) { Text(verbatim: "Reduce Motion") }
            Button {
                model.tuning = ShelfTuning()
            } label: {
                Text(verbatim: "Approved numbers")
            }
            Spacer()
            Text(
                verbatim: model.opened.map { "Opened \($0.title)" }
                    ?? "Move over the icons, or press Tab and the arrow keys."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(.background)
    }
}

#Preview("Start page dark", traits: .fixedLayout(width: 1320, height: 816)) {
    ShelfView().preferredColorScheme(.dark)
}

#Preview("Start page light", traits: .fixedLayout(width: 1320, height: 816)) {
    ShelfView().preferredColorScheme(.light)
}
