import SwiftUI

/// Confirms one encrypted request in the ordinary window that will perform it.
struct AssistantConfirmation: ViewModifier {
    /// The root registry or nil for a private window.
    let root: WindowSessions?
    /// Only a ready, foreground window may present a new decision.
    let available: Bool
    /// The currently selected space.
    let selected: UUID
    /// Library belonging to the visible space only.
    let library: LibraryAccess?
    /// Switches the actual window through its existing lifecycle.
    let choose: (UUID) async -> Bool

    @AppStorage(AssistantProposal.key) private var packet: Data?
    @AppStorage(AssistantAccess.key) private var grant: String?
    @State private var review: Decision?
    @State private var ready = false
    @State private var lastDecision: UUID?

    private struct Decision: Identifiable {
        let item: AssistantProposal
        let data: Data
        let spaces: [SpaceListing]
        let selected: UUID
        let title: LocalizedStringResource
        let details: String
        var id: UUID { item.id }
    }

    func body(content: Content) -> some View {
        content
            .task(id: !available || root == nil || grant == nil ? nil : packet) {
                guard available, review == nil, let packet, let root, let generation = AssistantAccess.grant(),
                    let cipher = try? await AssistantProposal.cipher(),
                    let item = try? AssistantProposal.open(packet, cipher: cipher, generation: generation),
                    lastDecision != item.id, item.current(packet), !Task.isCancelled, let action = item.action
                else { return }
                if action.tool == .route { await root.linkRules.load() }
                guard !Task.isCancelled, root.directory.loaded, item.current(packet) else { return }
                let fields = item.fields
                let title: LocalizedStringResource
                let details: String
                switch action.tool {
                case .select: title = "Switch this window to another space?"; details = fields["space"] ?? ""
                case .create: title = "Create this space?"; details = fields["space"] ?? ""
                case .edit:
                    title = "Rename this space?"
                    details = [fields["space"], fields["newName"]].compactMap { $0 }.joined(separator: "\n→ ")
                case .bookmark:
                    guard let space = fields["space"], let address = action.address,
                        action.detail == address.url.absoluteString
                    else { return }
                    title = "Add this bookmark to the named space?"
                    details = space + "\n" + action.detail
                case .route:
                    title = "Route incoming links to this space?"
                    details = [fields["domain"], fields["space"]].compactMap { $0 }.joined(separator: "\n→ ")
                case .proxy:
                    title = "Save this inactive proxy? This ends MCP sessions."
                    guard let endpoint = fields["endpoint"].flatMap({ ProxyEndpoint.parse($0) }) else { return }
                    // An endpoint without a scheme means plain HTTP. Show what will be saved.
                    let host = endpoint.host.contains(":") ? "[\(endpoint.host)]" : endpoint.host
                    details = [fields["name"], "\(endpoint.scheme.rawValue)://\(host):\(endpoint.port)"]
                        .compactMap { $0 }.joined(separator: "\n")
                default: return
                }
                ready = false
                review = Decision(
                    item: item, data: packet, spaces: root.directory.listings, selected: selected,
                    title: title, details: details)
            }
            .onChange(of: packet) { if review?.data != packet { review = nil } }
            .onChange(of: grant) { review = nil }
            .sheet(item: $review) { decision in
                VStack(alignment: .leading, spacing: Theme.group) {
                    Label("MCP request · Ordinary Plume", systemImage: "lock.shield").font(.headline)
                    Text(decision.title).font(.title2.bold())
                    let details = Text(verbatim: decision.details).font(.body.monospaced())
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ViewThatFits(in: .vertical) {
                        details
                        ScrollView { details }
                    }
                    .frame(maxHeight: Theme.question)
                    HStack {
                        Spacer()
                        Button("Decline") { resolve(decision, allow: false) }.keyboardShortcut(.cancelAction)
                        Button("Confirm change") { resolve(decision, allow: true) }
                            .disabled(!ready).accessibilityIdentifier("confirmAssistantChange")
                    }
                }
                .task {
                    do { try await Task.sleep(for: Theme.shieldDelay) } catch { return }
                    ready = true
                    do {
                        try await Task.sleep(for: .seconds(max(0, decision.item.deadline.timeIntervalSinceNow)))
                    } catch { return }
                    resolve(decision, allow: false)
                }
                .interactiveDismissDisabled()
                .frame(width: Theme.message)
                .padding(Theme.outer)
                .privacySensitive()
            }
    }

    private func resolve(_ decision: Decision, allow: Bool) {
        guard review?.id == decision.id else { return }
        lastDecision = decision.id
        review = nil
        let item = decision.item
        guard item.current(decision.data) else { return }
        let consent = allow && ready && NSApp.isActive && selected == decision.selected
        Task {
            let result: Bool
            if consent, let root, root.directory.listings == decision.spaces, !root.directory.busy,
                item.current(decision.data)
            {
                UserDefaults.standard.removeObject(forKey: AssistantProposal.key)
                result = await item.apply(root: root, selected: selected, library: library, choose: choose)
            } else {
                // No window can show the declined request again.
                if item.current(decision.data) { UserDefaults.standard.removeObject(forKey: AssistantProposal.key) }
                result = false
            }
            UserDefaults.standard.set((result ? "" : "-") + item.id.uuidString, forKey: AssistantProposal.receipt)
        }
    }
}

extension AssistantProposal {
    /// Applies an approved proposal through the ordinary window's existing services.
    /// - Parameters:
    ///   - root: The ordinary registry.
    ///   - selected: The space at confirmation.
    ///   - library: The selected window’s own library.
    ///   - choose: The window's normal space switch.
    /// - Returns: Whether the exact requested change succeeded.
    @MainActor func apply(
        root: WindowSessions, selected: UUID, library: LibraryAccess?,
        choose: (UUID) async -> Bool
    ) async -> Bool {
        guard let action, root.directory.loaded, !root.directory.busy else { return false }
        let directory = root.directory
        if action.tool == .proxy {
            guard let name = fields["name"], let raw = fields["endpoint"], let parsed = ProxyEndpoint.parse(raw),
                root.proxy.ready, !root.proxy.busy, !root.proxy.lockedOut,
                !root.proxy.configuration.endpoints.contains(where: { $0.name == name })
            else { return false }
            let endpoint = ProxyEndpoint(name: name, scheme: parsed.scheme, host: parsed.host, port: parsed.port)
            return await root.proxy.addEndpoint(endpoint)
        }
        guard let name = fields["space"] else { return false }
        var next = directory.listings
        if action.tool == .create {
            next.append(SpaceListing(SpaceDetails(id: UUID(), name: name, position: next.count)))
            guard SpaceListing.valid(next) else { return false }
            return await directory.save(next, removing: nil)
        }
        guard let index = next.firstIndex(where: { $0.name == name }) else { return false }
        let target = next[index].id
        switch action.tool {
        case .select: return await choose(target)
        case .edit:
            guard let replacement = fields["newName"] else { return false }
            next[index].name = replacement
            guard SpaceListing.valid(next) else { return false }
            return await directory.save(next, removing: nil)
        case .route:
            let links = root.linkRules
            guard let domain = fields["domain"].flatMap(LinkRule.domain), links.ready, !links.busy, !links.failed,
                links.rows.count < 128, !links.rows.contains(where: { $0.id == domain })
            else { return false }
            let rows = links.rows + [LinkRule(id: domain, target: .space(target))]
            await links.replace(rows)
            return !links.failed && links.rows == rows
        case .bookmark:
            guard selected == target, let library, let address = action.address else { return false }
            #if !DEBUG
                guard library.space == target else { return false }
            #endif
            do {
                let entry = LibraryEntry(address: address.url.absoluteString, title: address.authority)
                try await library.store.append([entry], to: .bookmarks, in: library.space)
                return true
            } catch { return false }
        default: return false
        }
    }
}
