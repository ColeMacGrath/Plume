// plume-allow: only UIApplication names Plume’s page in the system’s settings.
import SwiftUI

/// The glass with the words of a ``PageWarning``, and the way to Settings when only they can help.
struct PageNoticeCard: View {
    /// What to say.
    let warning: PageWarning
    /// The window.
    let stage: Stage
    /// Whether the keyboard is on the button that closes it.
    let focus: FocusState<Bool>.Binding
    /// Closes it.
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let place = stage.noticePlace
        HStack(alignment: .top, spacing: 4) {
            // The largest text can need more room than a small window has.
            ViewThatFits(in: .vertical) {
                words
                // The bar flashes once, because a line can end right at the edge.
                ScrollView { words }.scrollIndicatorsFlash(onAppear: true)
            }
            Button(action: close) {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            // It keeps its place in the corner, like the buttons of the bar.
            .dynamicTypeSize(...BarView.largest)
            .focused(focus)
            .accessibilityLabel("Dismiss")
            .padding([.top, .trailing], 4)
        }
        .frame(maxWidth: 400)
        .glassEffect(.regular.tint(stage.readableTint(scheme)), in: .rect(cornerRadius: 26))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pageNotice")
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
            stage.animate(Feel.drop) { stage.noticeHeight = height }
        }
        .onDisappear { stage.animate(Feel.drop) { stage.noticeHeight = 0 } }
        .frame(
            width: place.width, height: place.height,
            alignment: Alignment(horizontal: stage.callSide, vertical: .bottom)
        )
        .offset(x: place.minX, y: place.minY)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var words: some View {
        // Large words need the whole width, so the picture stands above them.
        let layout =
            size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Image(systemName: warning.symbol).font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: warning.text).font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                if warning.device != nil {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 16)
        .padding(.leading, 16)
    }
}

#if DEBUG
    private struct PageNoticeCardPreview: View {
        let stage: Stage
        @FocusState private var isFocused: Bool
        @State private var page = PageNavigation()

        var body: some View {
            ZStack {
                if let warning = PageWarning(page) {
                    PageNoticeCard(warning: warning, stage: stage, focus: $isFocused) {}
                }
            }
            .onAppear {
                if let address = AddressInput.destination("birds.example") {
                    page.location = .web(address, secure: true)
                    page.refusedLocation()
                }
            }
        }
    }

    #Preview {
        TouchPreview { PageNoticeCardPreview(stage: $0) }
    }
#endif
