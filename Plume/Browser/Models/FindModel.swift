import Observation

/// A transient search with one WebKit request and one latest pending edit.
@Observable final class FindModel {
    /// Whether the document has a find strip.
    private(set) var visible = false
    /// The value edited in the strip, never saved.
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            backwards = false
            changed = true
            enqueue()
        }
    }
    /// The view’s debounce key.
    private(set) var revision = 0
    /// The most recent keyboard focus request.
    private(set) var focus = 0
    /// The latest answer, or nil while typing or idle.
    private(set) var matched: Bool?
    /// Whether the input is outside the bounded search size.
    var tooLong: Bool { text.utf8.count > 2048 }
    @ObservationIgnored private var backwards = false
    @ObservationIgnored private var changed = false
    @ObservationIgnored private var pending = false
    @ObservationIgnored private var searching = false

    private func enqueue() {
        pending = false
        matched = nil
        revision += 1
    }

    /// Presents or refocuses Find.
    func show() {
        visible = true
        focus += 1
    }

    /// Requests one immediate match in the chosen direction.
    ///
    /// - Parameter backwards: Whether to move toward the start of the page.
    func move(backwards: Bool) {
        guard visible, !text.isEmpty, !tooLong else { return }
        changed = false
        self.backwards = backwards
        enqueue()
    }

    /// Submits the latest phrase after a short typing pause.
    ///
    /// - Parameter page: The requesting document.
    func submit(on page: PageNavigation) async {
        // Opening the field needs no WebKit search. Only clear an earlier match after an edit.
        guard changed || !text.isEmpty else { return }
        let request = revision
        if changed && !text.isEmpty {
            do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
        }
        guard !Task.isCancelled, visible, request == revision else { return }
        pending = true
        start(on: page)
    }

    private func start(on page: PageNavigation) {
        guard pending, !searching, let find = page.find else { return }
        pending = false
        searching = true
        let request = revision
        let query = tooLong ? "" : text
        find(query, backwards) { [weak self, weak page] result in
            guard let self else { return }
            searching = false
            if revision == request && visible && !query.isEmpty { matched = result }
            if let page, pending { start(on: page) }
        }
    }

    /// Forgets the phrase and asks WebKit to clear the selection.
    ///
    /// - Parameter page: The document that received the search.
    func dismiss(on page: PageNavigation) {
        guard visible else { return }
        visible = false
        text = ""
        changed = false
        enqueue()
        pending = true
        start(on: page)
    }
}
