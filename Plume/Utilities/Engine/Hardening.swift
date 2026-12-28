import Foundation
import Observation

/// The two defaults a single website store can see without sharing site choices.
struct Hardening {
    /// The switch that covers all ordinary and private WebKit pages.
    let all: HardeningChoice
    /// The switch for one ordinary space or for private browsing.
    let scope: HardeningChoice

    /// Whether a site without an explicit choice uses the isolated process.
    var enabled: Bool { all.enabled || scope.enabled }

    /// Changes whenever either switch moves, even if it returns to its old position.
    var revision: Int { all.revision + scope.revision }
}

/// One local preference, shared by the windows it covers.
@Observable final class HardeningChoice {
    private let saved: SealedSwitch?
    private var value: Bool
    /// The generation of this choice for WebKit’s suspended pages.
    private(set) var revision = 0
    /// Whether the last change could not be verified on disk.
    private(set) var failed = false

    /// The verified choice, with isolation on if a saved decision is missing or damaged.
    var enabled: Bool {
        get { value }
        set {
            guard value != newValue || failed else { return }
            if let saved {
                saved.write(newValue)
                let restored = saved.read()
                failed = restored != newValue || saved.isUndecided
                value = failed || restored
            } else {
                value = newValue
            }
            revision += 1
        }
    }

    /// Reads a local choice once, after the installation key is ready.
    ///
    /// - Parameters:
    ///   - key: The name of the scope, including the identifier for an ordinary space.
    ///   - initial: The starting position before the first decision.
    ///   - defaults: Persistent preferences, or nil for temporary use.
    init(key: String, initial: Bool, defaults: UserDefaults?) {
        let saved = defaults.map { SealedSwitch(key: key, safe: true, defaults: $0, hadPlainValue: false) }
        self.saved = saved
        if let saved, !saved.isUndecided || defaults?.object(forKey: "protected." + key) != nil {
            value = saved.read()
        } else {
            value = initial
        }
    }
}
