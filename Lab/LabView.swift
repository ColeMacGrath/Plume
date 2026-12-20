import SwiftUI

/// Available preview names for the picker and the -lab-experiment launch argument.
enum LabExperiment: String {
    /// Compare window materials over synthetic backgrounds.
    case surfaces
    /// Adjust the magnification of sample icons.
    case shelf
}

/// Selects a local preview or shows the picker for unknown launch arguments.
struct LabView: View {
    /// The active preview, shared with the File menu.
    @Binding var experiment: LabExperiment?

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
            case .surfaces: SurfacesView()
            case .shelf: ShelfView()
            case nil:
                VStack(spacing: 14) {
                    Text("Plume Lab").font(.largeTitle.bold())
                    Text("Offline previews").font(.headline)
                    HStack(spacing: 12) {
                        Button("Glass and backgrounds", systemImage: "rectangle.on.rectangle") {
                            experiment = .surfaces
                        }
                        Button("Shelf magnification", systemImage: "dock.rectangle") {
                            experiment = .shelf
                        }
                    }
                    .controlSize(.large)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .environment(\.previewSelection, $experiment)
        .preferredColorScheme(look)
        .onAppear {
            let options = UserDefaults.standard
            let width = options.double(forKey: "lab-width")
            let height = options.double(forKey: "lab-height")
            if width > 0, height > 0, let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                window.setContentSize(NSSize(width: width, height: height))
            }
        }
    }
}

extension EnvironmentValues {
    /// Returns from either interactive preview to the list.
    @Entry var previewSelection: Binding<LabExperiment?> = .constant(nil)
}
