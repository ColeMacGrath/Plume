import SwiftUI

/// The logins offered under a website's sign-in field.
struct LoginSuggestions: View {
    /// The page's login state.
    let login: PageLogin
    /// The verified site that owns the field.
    let site: String
    @Environment(\.plumeTheme) private var theme
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var still

    /// The field whose suggestions have been on screen long enough to be read.
    @State private var settled: LoginField?

    private static let radius: CGFloat = 12

    var body: some View {
        if let field = login.field {
            let count = CGFloat(login.passkeys.count + login.matches.count + 1)
            let height = count * Theme.commandRow + Theme.compact * 2
            GeometryReader { space in
                let width = min(max(field.bounds.width, Theme.tabPreview.width), Theme.question)
                let below = field.bounds.maxY + Theme.compact
                let above = field.bounds.minY - Theme.compact - height
                let flipped = below + height > space.size.height && above >= 0
                list
                    .frame(width: width, height: height)
                    .offset(
                        x: min(max(field.bounds.minX, 0), max(0, space.size.width - width)),
                        // A field outside the page can't pull the list over the browser's own controls.
                        y: min(max(flipped ? above : below, 0), max(0, space.size.height - height)))
            }
            // A website could put the field where the person is about to click.
            .task(id: field) {
                do { try await Task.sleep(for: Theme.shieldDelay) } catch { return }
                settled = field
            }
            .transition(OpacityTransition().combined(with: ScaleTransition(still ? 1 : 0.97, anchor: .top)))
            .onAppear {
                AccessibilityNotification.Announcement(
                    String(localized: "Saved logins available. Press Down Arrow to choose.")
                ).post()
            }
        }
    }

    private func choose(_ action: () -> Void) {
        if settled == login.field { action() }
    }

    private var list: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius)
        let solid = opaque || theme.increased || !active
        return VStack(spacing: 0) {
            ForEach(Array(login.passkeys.enumerated()), id: \.element.id) { index, item in
                LoginRow(
                    title: item.name.isEmpty ? Text("Passkey") : Text(verbatim: item.name),
                    detail: Text("Passkey for \(item.site)"), symbol: "person.badge.key.fill",
                    selected: login.row == index
                ) { choose { login.use(item) } }
            }
            ForEach(Array(login.matches.enumerated()), id: \.element.id) { index, item in
                LoginRow(
                    title: item.name.isEmpty ? Text("Saved password") : Text(verbatim: item.name),
                    detail: Text(verbatim: item.site), symbol: "person.crop.circle",
                    selected: login.row == login.passkeys.count + index
                ) { choose { login.use(item) } }
            }
            LoginRow(
                title: login.matches.isEmpty ? Text("Passwords…") : Text("Other Passwords…"),
                detail: Text(verbatim: site), symbol: "key.fill",
                selected: login.row == login.passkeys.count + login.matches.count
            ) { choose { login.choose() } }
        }
        .padding(Theme.compact)
        .foregroundStyle(theme.ink)
        .background {
            // The same Liquid Glass as website questions.
            shape.fill(solid ? theme.surface : .clear)
                .glassEffect(solid ? .identity : .regular.tint(theme.tint), in: shape)
                .overlay { shape.strokeBorder(theme.divider) }
                .shadow(color: opaque ? .clear : theme.shadow, radius: Theme.margin, y: Theme.gap)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Login suggestions")
        .privacySensitive()
    }
}

#if DEBUG
    #Preview("New site") {
        LoginSuggestions(login: .preview(), site: "birds.example").frame(width: 480, height: 240)
    }
    #Preview("Long site") {
        LoginSuggestions(login: .preview(), site: "accounts.a-very-long-subdomain.of-an-example.example")
            .frame(width: 480, height: 240)
    }
#endif
