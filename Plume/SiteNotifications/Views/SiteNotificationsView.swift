import SwiftUI

/// A document-only choice that explains both the awake cost and the visible notification.
struct SiteNotificationsView: View {
    /// This ordinary space's shared budget and count.
    let model: SiteNotificationsModel
    /// The page that owns this choice.
    let page: PageNavigation
    /// The authenticated authority in this request.
    let site: String
    @State private var requesting = false
    @FocusState private var closing: Bool

    var body: some View {
        QuestionCard {
            VStack(alignment: .leading, spacing: Theme.inset) {
                QuestionHeading(title: "Tab notifications", symbol: "bell.fill", site: site)
                if page.alertsActive {
                    Text("Watching this tab until it closes or navigates.")
                } else {
                    Text(
                        "Watch for an unread count in the page title. This keeps the tab awake and shows the site name in Mac alerts."
                    )
                }
                Text("Tabs awake for alerts · \(model.count) of \(SiteNotificationsModel.limit)")
                    .monospacedDigit()
                    .accessibilityIdentifier("watcherCount")
                if !page.alertsActive && !model.hasRoom {
                    Text("Stop alerts on another tab in this space first.")
                } else if page.alertsDenied {
                    Text("Couldn’t start alerts. Check notification settings or try another page.")
                }
                HStack(spacing: Theme.space) {
                    Button("Done") { page.showingAlerts = false }
                        .keyboardShortcut(.cancelAction)
                        .focused($closing)
                    if page.alertsActive {
                        Button("Stop alerts") { page.endAlerts() }.accessibilityIdentifier("stopAlerts")
                    } else {
                        Button("Allow for this tab") { requesting = true }.disabled(requesting || !model.hasRoom)
                            .accessibilityIdentifier("allowAlerts")
                    }
                }
                .buttonStyle(.glass)
                .defaultFocus($closing, true)
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
        }
        .task(id: requesting) {
            guard requesting, page.secureSite == site else { return }
            await model.allow(page)
            requesting = false
        }
    }
}

#if DEBUG
    private extension SiteNotificationsView {
        static func sample(long: Bool = false, denied: Bool = false) -> some View {
            let page = FakePage.website(long: long).navigation
            page.showingAlerts = true
            page.alertsDenied = denied
            return Self(model: SiteNotificationsModel(), page: page, site: page.secureSite ?? "birds.example")
                .padding(.top, Theme.outer)
                .frame(width: Theme.minimum.width - Theme.sidebar, height: Theme.minimum.height, alignment: .topLeading)
                .background(Theme.canvas)
        }
    }

    #Preview("No watchers") { SiteNotificationsView.sample().preferredColorScheme(.light) }
    #Preview("Long site") { SiteNotificationsView.sample(long: true).preferredColorScheme(.dark) }
    #Preview("Denied") { SiteNotificationsView.sample(denied: true) }
#endif
