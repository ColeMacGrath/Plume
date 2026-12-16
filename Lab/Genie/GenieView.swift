import SwiftUI

/// The window of step 1.2: the numbers to tune on the left, and the page on the right.
///
/// Launch arguments: `-lab-hold 0.55` stops the sheet at that moment, `-lab-site 4` chooses the icon, `-lab-no-picture YES` forgets the prepared picture,
/// `-lab-calm YES` tries Reduce Motion, and `-lab-flights 20` opens and closes that many times, for measuring.
struct GenieView: View {
    /// The moment to stop the sheet at, or `nil` to start with the start page.
    var held =
        UserDefaults.standard.object(forKey: "lab-hold") == nil ? nil : UserDefaults.standard.double(forKey: "lab-hold")

    @State private var model = GenieModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            GenieControls(model: model).frame(width: 248)
            GenieStage(model: model)
        }
        .ignoresSafeArea()
        .onChange(of: reduceMotion, initial: true) {
            model.isCalm = reduceMotion || UserDefaults.standard.bool(forKey: "lab-calm")
        }
        .task {
            let options = UserDefaults.standard
            let site = GenieSite.all[
                min(max(options.object(forKey: "lab-site") == nil ? 3 : options.integer(forKey: "lab-site"), 0), 7)]
            await model.prepare(site)
            if options.bool(forKey: "lab-no-picture") { model.forget() }
            if let held { model.hold(at: held, site) }
            await model.fly(times: options.integer(forKey: "lab-flights"), site)
        }
        .onDisappear { model.stop() }
    }
}

extension GenieModel {
    /// Opens and closes one site many times, with a short rest between flights, and prints what the pictures took.
    func fly(times: Int, _ site: GenieSite) async {
        guard times > 0 else { return }
        for _ in 0..<times where !Task.isCancelled {
            open(site)
            for await phase in Observations({ self.phase }) where phase == .open { break }
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
            close()
            for await phase in Observations({ self.phase }) where phase == .start { break }
            say(note)
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
        }
        guard !Task.isCancelled else { return }
        say("DONE")
    }

    private func say(_ line: String) {
        print(line)
        // `stdout` is a global variable from C, which Swift can't prove safe. Only the main actor uses it here.
        unsafe fflush(stdout)
    }
}

#Preview("Picture 03", traits: .fixedLayout(width: 1320, height: 816)) { GenieView(held: 0.26) }
#Preview("Picture 04", traits: .fixedLayout(width: 1320, height: 816)) { GenieView(held: 0.55) }
#Preview("Picture 05", traits: .fixedLayout(width: 1320, height: 816)) { GenieView(held: 0.74) }
#Preview("Arrived", traits: .fixedLayout(width: 1320, height: 816)) { GenieView(held: 1) }
#Preview("Start page", traits: .fixedLayout(width: 1320, height: 816)) { GenieView(held: nil) }
