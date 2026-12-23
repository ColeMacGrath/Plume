import SwiftUI

/// Ends one tab’s call and leaves every other call running.
struct EndCallButton: View {
    /// The calling document.
    let call: PageNavigation
    /// Its verified site, never the title a page chose for itself.
    let site: String
    /// Whether the button stands under an icon in the rail.
    var compact = false
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let devices = CallDevices.names(call)
        Button {
            call.endCall()
        } label: {
            Image(systemName: "phone.down.fill")
                .foregroundStyle(theme.hangUp)
                .frame(width: compact ? Theme.railTile.width : Theme.row, height: compact ? Theme.initial : Theme.row)
                .background(
                    compact ? theme.hangUp.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: Theme.gap)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("End call on \(site)"))
        .accessibilityValue(Text(verbatim: devices))
        .accessibilityHint("Closes the calling page and keeps its tab")
        .help(Text("End call and close its page\n\(site): \(devices)"))
    }
}
