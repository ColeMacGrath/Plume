import SwiftUI

/// The resting size of the shelf's icons, and how far they grow under the pointer.
struct ShelfSettings: View {
    /// The preferences of this device.
    @Bindable var model: SettingsModel

    var body: some View {
        Section("Start Page") {
            Picker("Shelf icon size", selection: $model.shelfSize) {
                Text("Small").tag(SettingsModel.ShelfSize.small)
                Text("Standard").tag(SettingsModel.ShelfSize.standard)
                Text("Large").tag(SettingsModel.ShelfSize.large)
            }
            .accessibilityIdentifier("shelfSize")
            Picker("Shelf magnification", selection: $model.shelfMagnification) {
                Text("Off").tag(SettingsModel.ShelfMagnification.off)
                Text("Standard").tag(SettingsModel.ShelfMagnification.standard)
                Text("Strong").tag(SettingsModel.ShelfMagnification.strong)
            }
            .accessibilityIdentifier("shelfMagnification")
        }
    }
}

#if DEBUG
    #Preview { Form { ShelfSettings(model: SettingsModel(defaults: nil)) } }
#endif
