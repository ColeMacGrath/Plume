import SwiftUI

#if DEBUG
    /// A memory-only queue of destinations supplied by other apps.
    @Observable final class MiniLinks {
        private struct Entry {
            let owner: UUID
            let link: WebAddress
            let scripts: ScriptPolicy?
            let open: (WebAddress, UUID) async -> Bool
        }

        /// The only loaded incoming document.
        private(set) var current: PeekModel?
        /// Whether a space is opening a requested tab.
        private(set) var busy = false
        /// Whether the requested space is no longer available.
        private(set) var failed = false
        @ObservationIgnored private var entries: [Entry] = []

        /// Enqueues a checked external address without writing it to a scene identifier.
        ///
        /// - Parameters:
        ///   - address: A validated and cleaned HTTPS URL.
        ///   - owner: An ordinary scene identity.
        ///   - scripts: The receiving window's restrictions.
        ///   - open: Explicit action to visit the destination in a chosen space.
        /// - Returns: False for insecure or excessive requests.
        func enqueue(
            _ address: WebAddress, owner: UUID, scripts: ScriptPolicy?,
            open: @escaping (WebAddress, UUID) async -> Bool
        ) -> Bool {
            guard entries.count < 16, address.url.scheme == "https" else { return false }
            entries.append(Entry(owner: owner, link: address, scripts: scripts, open: open))
            if current == nil { present() }
            return true
        }

        private func present() {
            current?.close()
            current = nil
            failed = false
            guard let first = entries.first else { return }
            current = PeekPresentation.make(PreviewLink(address: first.link, point: .zero), scripts: first.scripts)
        }

        /// Opens the current committed link in the chosen ordinary space.
        ///
        /// - Parameters:
        ///   - address: The destination seen when the menu opened.
        ///   - space: The selected space.
        func keep(_ address: WebAddress, in space: UUID) async {
            guard !busy, let item = current, let entry = entries.first, item.destination == address else { return }
            busy = true
            defer { busy = false }
            let opened = await entry.open(address, space)
            guard current === item else { return }
            if opened { advance() } else { failed = true }
        }

        /// Discards one page before starting the next, if any.
        func advance() {
            if !entries.isEmpty { entries.removeFirst() }
            present()
        }

        /// Forgets links tied to a closing source window, or the entire queue on mini-window close.
        ///
        /// - Parameter owner: A closing scene identity, or nil to discard everything.
        func clear(_ owner: UUID? = nil) {
            let replace = owner == nil || entries.first?.owner == owner
            entries.removeAll { owner == nil || $0.owner == owner }
            if replace { present() }
        }
    }
#endif
