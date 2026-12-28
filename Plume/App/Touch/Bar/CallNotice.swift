import SwiftUI

/// Every call in progress, above the bar, so a camera or microphone in a hidden tab always has a way to end.
struct CallNotice: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Read before the calls, so a card that closes in the same moment as a call returns is never missed.
        let isCovered = stage.card != nil || stage.isStripOpen || stage.isGridShown
        let place = stage.callPlace
        let calls = stage.browser.tabs.calls.filter { !$0.hidesCall }
        if !calls.isEmpty, !isCovered {
            // No glass container: there is nearly always one call, and a container keeps its glass from fading as it leaves.
            VStack(spacing: 8) {
                ForEach(calls, id: \.searchIdentity) { call in
                    if let site = call.secureSite { row(call, site: site) }
                }
            }
            // The row stands on this line, however many calls there are.
            .frame(
                width: place.width, height: place.maxY,
                alignment: Alignment(horizontal: stage.callSide, vertical: .bottom)
            )
            .offset(x: place.minX)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .transition(.opacity)
        }
    }

    private func row(_ call: PageNavigation, site: String) -> some View {
        HStack(spacing: 10) {
            CallDevices(call: call)
            Text(verbatim: site).font(.footnote.weight(.semibold)).lineLimit(1).truncationMode(.head)
                .accessibilityIdentifier("captureSite")
            HStack(spacing: 0) {
                HideCallButton(call: call, site: site)
                EndCallButton(call: call, site: site)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(minHeight: 44)
        .glassEffect(.regular.tint(stage.readableTint(scheme)), in: .capsule)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .modifier(HideCallSwipe(calls: [call]))
    }
}

extension Stage {
    /// The calls stand over the address, wherever that is.
    var callSide: HorizontalAlignment {
        guard !isMac, window.rail != nil, !window.isAddressFull else { return .center }
        return geometry.addressSide == .leading ? .leading : .trailing
    }

    /// The line the calls stand on, above the main button, and the width they may take.
    var callPlace: CGRect {
        guard !isMac else {
            return CGRect(
                x: pageArea.minX + 16, y: 0, width: max(0, pageArea.width - 32),
                height: window.size.height - max(window.insets.bottom, 16))
        }
        let main = frame(.main), left = window.leadingRoom + 14, right = window.size.width - window.trailingRoom - 14
        return CGRect(x: left, y: 0, width: max(0, right - left), height: main.center.y - main.size.height / 2 - 12)
    }
}
