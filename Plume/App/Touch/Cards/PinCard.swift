import SwiftUI

/// Changes the name and address of a pinned site, or removes it.
struct PinCard: View {
    /// The pinned tab as it was when the card opened.
    let pin: Tab
    /// The window.
    let stage: Stage
    @State private var name: String
    @State private var address: String

    /// Fills in the saved name and address.
    ///
    /// - Parameters:
    ///   - pin: The pinned tab.
    ///   - stage: The window.
    init(pin: Tab, stage: Stage) {
        self.pin = pin
        self.stage = stage
        _name = State(initialValue: pin.pinCaption ?? stage.browser.tabs.caption(for: pin))
        _address = State(initialValue: pin.savedAddress?.url.absoluteString ?? "")
    }

    private var destination: WebAddress? { Tab.pinDestination(address) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                TouchIcon(tab: stage.browser.handle(pin.id), side: 40)
                Text("Edit Pin").font(.headline)
            }
            TextField("Name", text: $name).modifier(PinField(isWrong: false)).submitLabel(.done).onSubmit(save)
                .accessibilityLabel("Name")
            TextField("Address", text: $address).modifier(PinField(isWrong: destination == nil))
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done)
                .onSubmit(save)
                .accessibilityLabel("Address")
            HStack(spacing: 10) {
                Button("Remove", role: .destructive) {
                    stage.closeCard()
                    if let pin = stage.pins.first(where: { $0.id == pin.id }) { stage.removePin(pin) }
                }
                .foregroundStyle(.red)
                Spacer()
                Button("Cancel") { stage.closeCard() }
                Button("Save", action: save).fontWeight(.semibold).disabled(destination == nil)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        .padding(20)
    }

    private func save() {
        guard let destination else { return }
        let changed = destination == pin.savedAddress ? nil : destination
        if stage.browser.tabs.customize(pin, name: name, artwork: pin.artwork, address: changed) { stage.closeCard() }
    }
}

private struct PinField: ViewModifier {
    let isWrong: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .frame(height: 46)
            .background(.fill.tertiary, in: .capsule)
            .overlay { Capsule().strokeBorder(.red, lineWidth: isWrong ? 1.5 : 0) }
    }
}
