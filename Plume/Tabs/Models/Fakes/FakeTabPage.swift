#if DEBUG
    /// A page that exposes activity and lifetime for tab tests.
    final class FakeTabPage: TabContent {
        var draft = ""
        /// The simulated navigation state.
        let navigation = PageNavigation()
        /// Conditions that can prevent sleep.
        var activity = PageActivity()
        /// A test action performed during the sleep decision.
        var onCheck: (() -> Void)?
        /// Whether the page has released its resources.
        private(set) var closed = false

        func prepareForSleep(allowPicture: Bool) async -> PageRestoration? {
            onCheck?()
            if !draft.isEmpty || activity.mustStayAwake { return nil }
            if case .web(let address, _) = navigation.location { return PageRestoration(address: address) }
            return PageRestoration(address: nil)
        }

        func relinquishInput() -> Bool { true }
        func takeInput() {}

        func close() {
            draft = ""
            closed = true
        }
    }
#endif
