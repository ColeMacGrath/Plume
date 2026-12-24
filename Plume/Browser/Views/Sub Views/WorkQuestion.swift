import SwiftUI

/// Asks before a website uses the Mac's work account or a certificate.
struct WorkQuestion: View {
    /// The verified site that asks.
    let item: PageQuestion
    /// What the site could use.
    let request: WorkRequest
    /// The receiver of the answer.
    let panels: PagePanels
    @State private var choice = 0
    @FocusState private var refusing: Bool

    var body: some View {
        QuestionCard(width: Theme.message) {
            VStack(alignment: .leading, spacing: Theme.inset) {
                QuestionHeading(
                    title: request.certificates.isEmpty ? "Use your work account?" : "Use your certificate?",
                    symbol: request.certificates.isEmpty ? "building.2.fill" : "person.text.rectangle.fill",
                    site: item.site, compact: true)
                if request.certificates.count > 1 {
                    Picker("Certificate", selection: $choice) {
                        ForEach(Array(request.certificates.enumerated()), id: \.offset) { index, name in
                            Text(verbatim: name).tag(index)
                        }
                    }
                } else if let name = request.certificates.first {
                    Text(verbatim: name).font(Theme.body.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                }
                Text(
                    request.certificates.isEmpty
                        ? "This site will learn who you are from the account your Mac uses at work."
                        : "This site will learn who you are from the name in your certificate."
                )
                .font(Theme.body.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.space) {
                    Button("Cancel") { panels.finish(item, value: nil) }
                        .keyboardShortcut(.cancelAction)
                        .focused($refusing)
                    Button("Just Once") { panels.finish(item, value: "once:\(choice)") }
                        .agrees()
                        .accessibilityIdentifier("workOnce")
                    if request.remembers {
                        Button("Always for This Site") { panels.finish(item, value: "always:\(choice)") }
                            .agrees()
                            .accessibilityIdentifier("workAlways")
                    }
                }
                .buttonStyle(.glass)
            }
            .defaultFocus($refusing, true)
        }
        .privacySensitive()
    }
}

#if DEBUG
    #Preview("Account") {
        WorkQuestion(
            item: PageQuestion(site: "intranet.example", kind: .alert, message: ""),
            request: WorkRequest(certificates: [], remembers: true), panels: PagePanels())
    }
    #Preview("Certificates") {
        WorkQuestion(
            item: PageQuestion(site: "intranet.example", kind: .alert, message: ""),
            request: WorkRequest(certificates: ["Robin", String(repeating: "Wren ", count: 40)], remembers: true),
            panels: PagePanels())
    }
    #Preview("Private window") {
        WorkQuestion(
            item: PageQuestion(site: "intranet.example", kind: .alert, message: ""),
            request: WorkRequest(certificates: ["Robin"], remembers: false), panels: PagePanels())
    }
#endif
