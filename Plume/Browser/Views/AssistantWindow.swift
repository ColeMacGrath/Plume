import SwiftUI

/// Permanent native controls outside a temporary document, including a way to revoke access.
struct AssistantWindow: View {
    /// The session that directly owns this window's web view.
    let session: BrowserAssistant
    /// Ends the entire connection.
    let end: () -> Void
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 0) {
            if !session.automatic || session.review != nil {
                VStack(alignment: .leading, spacing: Theme.group) {
                    Label("Temporary session", systemImage: "lock.shield")
                        .font(.headline)
                    if let family = session.review?.action.client ?? session.client {
                        let name = family.isEmpty ? String(localized: "Unknown client") : family
                        Text("\(name) · Unverified · PID \(String(ProcessInfo.processInfo.processIdentifier))")
                            .font(.callout)
                    }
                    Text("Only this temporary window is shared.")
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                    if let review = session.review {
                        AssistantReview(review: review) { allow, options in
                            session.answer(
                                review.id, allow: allow && active && NSApp.isActive, options: options)
                        }
                        .id(review.id)
                        .transition(.opacity)
                    } else {
                        if session.waiting {
                            Text("Switch to an ordinary Plume window to review this change.")
                        } else if session.stopped {
                            Text("Connection lost. Restart the assistant to reconnect.")
                        } else if let approved = session.approved {
                            Label(
                                approved
                                    ? LocalizedStringKey("Request approved") : LocalizedStringKey("Request declined"),
                                systemImage: approved ? "checkmark.circle" : "xmark.circle")
                        } else {
                            Text("Waiting for a request…")
                        }
                        Spacer()
                    }
                    Divider()
                    Button("End session", systemImage: "stop.circle", action: end)
                        .accessibilityIdentifier("endSession")
                }
                .font(Theme.body)
                .padding(Theme.outer)
                .frame(width: Theme.question)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .background(
                    solid || contrast == .increased ? AnyShapeStyle(.background) : AnyShapeStyle(.regularMaterial)
                )
                .animation(still ? nil : .easeOut(duration: Theme.questionFade), value: session.review?.id)
                Divider()
            }
            if let model = session.browser {
                VStack(spacing: 0) {
                    if !session.automatic || session.review != nil {
                        SiteIdentity(location: model.navigation.location).padding(Theme.inset)
                        Divider()
                    }
                    BrowserView(model: model, inTransit: session.review != nil, openChild: { _ in }) {
                        EmptyView()
                    }
                    .allowsHitTesting(session.review == nil)
                    .disabled(session.review != nil)
                    .accessibilityHidden(session.review != nil)
                    .overlay(alignment: .top) {
                        if session.automatic && session.review == nil {
                            AssistantControls(session: session, location: model.navigation.location, end: end)
                                .transition(.opacity)
                        }
                    }
                    .animation(still ? nil : .easeOut(duration: Theme.questionFade), value: session.automatic)
                }
                .id(ObjectIdentifier(model))
            } else {
                VStack(spacing: Theme.space) {
                    Coast().frame(width: Theme.coast.width, height: Theme.coast.height)
                        .accessibilityHidden(true)
                    Text(session.paused ? "Browsing paused" : "No page open").font(.title2.bold())
                    if session.paused { Text("Approve a new visit to resume. Session scripts are off.") }
                    Text("Ask your assistant to open an HTTPS page.")
                        .multilineTextAlignment(.center)
                }
                .padding(Theme.outer)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: Theme.minimum.width, minHeight: Theme.minimum.height)
        .privacySensitive()
        .onChange(of: active) {
            if !active, let review = session.review { session.answer(review.id, allow: false) }
        }
    }
}

#if DEBUG
    #Preview { AssistantWindow(session: BrowserAssistant(proxy: ProxyController(), authorized: { true }), end: {}) }
#endif
