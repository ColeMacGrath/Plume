import Foundation

/// Whether Chromium may ask for website addresses over an encrypted connection.
///
/// It starts off, so Chromium asks the same way as the rest of the Mac. Chromium has one resolver for the whole
/// process, so the choice covers every space. The engine keeps it off while any open space has proxy rules.
@Observable final class SecureDNS {
    /// The app’s choice, shared by every space.
    static let shared = SecureDNS()

    /// The person’s choice.
    var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            saved.write(enabled)
            use(enabled)
        }
    }

    @ObservationIgnored private let saved: SealedSwitch
    @ObservationIgnored private let use: (Bool) -> Void

    /// Reads the saved choice without contacting anyone.
    ///
    /// - Parameters:
    ///   - saved: Where the choice is kept. Tests supply their own.
    ///   - use: Tells a running engine about a change.
    init(
        saved: SealedSwitch = SealedSwitch(key: "chromium.secureDNS", safe: false, defaults: .standard),
        use: @escaping (Bool) -> Void = { ChromiumEngine.shared.useSecureDNS($0) }
    ) {
        self.saved = saved
        self.use = use
        enabled = saved.read()
    }
}
