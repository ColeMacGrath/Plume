import SwiftUI

/// The things that can be tried in Lab.
enum LabExperiment: String, CaseIterable, Identifiable {
    /// Step 1.1: Safari extensions in the sandbox.
    case extensions
    /// Step 1.2: a page that comes out of its icon.
    case genie
    /// Step 1.3: smoked glass sidebar and clear start page surfaces.
    case surfaces
    /// Step 1.4: start page shelf magnification under pointer and keyboard.
    case shelf
    /// Step 1.6 tries page zoom, tab overview and floating video.
    case pinch
    /// Step 1.7 checks sign-in options on a simulated page.
    case signIn

    var id: Self { self }

    /// Its name on the first screen.
    var title: String {
        switch self {
        case .extensions: "1.1 Safari extensions"
        case .genie: "1.2 The genie"
        case .surfaces: "1.3 Smoked glass & start page"
        case .shelf: "1.4 The shelf"
        case .pinch: "1.6 Pinch and floating video"
        case .signIn: "1.7 Signing in"
        }
    }
}

/// Lab's window: a list of the experiments, and then the one that was chosen.
///
/// The launch argument `-lab-experiment genie` goes straight to one, `-lab-look dark` or `light` doesn't follow the Mac's look,
/// and `-lab-width` / `-lab-height` set the window's content size.
/// Picture runs disable sign-in in the picker. Direct sign-in launches skip the camera.
/// With `-lab-picture 3` it brings itself to the front and, after that many seconds, prints a picture of its window: see ``LabCamera``.
struct LabView: View {
    @State private var experiment = UserDefaults.standard.string(forKey: "lab-experiment").flatMap(LabExperiment.init)

    private let pictureDelay = UserDefaults.standard.double(forKey: "lab-picture")
    private let replaysPinch = UserDefaults.standard.bool(forKey: "lab-pinch-replay")

    private var look: ColorScheme? {
        switch UserDefaults.standard.string(forKey: "lab-look") {
        case "dark": .dark
        case "light": .light
        default: nil
        }
    }

    var body: some View {
        Group {
            switch experiment {
            case .extensions: ExtensionsView()
            case .genie: GenieView()
            case .surfaces: SurfacesView()
            case .shelf: ShelfView()
            case .signIn: SignInView()
            case .pinch:
                PinchView().task {
                    // Return to the picker during a leak trace so both pages should be released.
                    guard UserDefaults.standard.bool(forKey: "lab-pinch-release") else { return }
                    do {
                        try await Task.sleep(for: .seconds(10))
                        experiment = nil
                    } catch {
                        return
                    }
                }
            case nil:
                LabExperimentPicker(blocksSignIn: pictureDelay > 0 || replaysPinch) { experiment = $0 }
            }
        }
        .preferredColorScheme(look)
        .onAppear {
            let options = UserDefaults.standard
            let width = options.double(forKey: "lab-width")
            let height = options.double(forKey: "lab-height")
            if width > 0, height > 0, let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                window.setContentSize(NSSize(width: width, height: height))
            }
        }
        .task {
            let seconds = pictureDelay
            guard experiment != .signIn, seconds > 0 else { return }
            // WebKit stops drawing a page whose window is covered, so from behind its place would be empty.
            NSApp.activate()
            guard (try? await Task.sleep(for: .seconds(seconds))) != nil else { return }
            await LabCamera.show(experiment?.rawValue ?? "start")
        }
    }
}

/// The list of experiments shown when Lab opens without a launch argument.
struct LabExperimentPicker: View {
    /// Whether a camera run could capture a sign-in prompt.
    let blocksSignIn: Bool

    /// Opens the chosen experiment.
    let choose: (LabExperiment) -> Void

    var body: some View {
        VStack(spacing: 12) {
            ForEach(LabExperiment.allCases) { choice in
                Button {
                    choose(choice)
                } label: {
                    Text(verbatim: choice.title).frame(width: 220)
                }
                .disabled(blocksSignIn && choice == .signIn)
            }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
