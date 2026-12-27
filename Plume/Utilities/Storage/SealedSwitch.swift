import Foundation

/// One switch that only Plume can turn, because a change made from outside goes back to its safe position.
///
/// The value is sealed with the installation’s key and its digest is kept in the Keychain.
struct SealedSwitch {
    /// The name of the preference.
    let key: String
    /// The position to use when the saved one is missing, changed or can’t be read.
    let safe: Bool
    /// Where the sealed value is kept.
    let defaults: UserDefaults
    /// Sets the receipts of one test apart from the others.
    var scope = ""
    /// Whether an earlier version kept this position as a plain value, which then counts once.
    ///
    /// Turn it off for a switch that was sealed from its first version. A plain value there comes from outside Plume.
    var hadPlainValue = true

    private var receipt: String { "switch." + key + scope }

    /// Whether nobody ever chose a position here.
    ///
    /// A choice that was deleted outside Plume left its receipt, so it still counts as one.
    var isUndecided: Bool {
        guard defaults.data(forKey: "protected." + key) == nil,
            !hadPlainValue || defaults.object(forKey: key) == nil
        else { return false }
        do { return try !DecisionReceipt.exists(receipt) } catch { return false }
    }

    /// Reads the saved position.
    ///
    /// A plain value from an earlier version counts once, before Plume has ever sealed this switch.
    ///
    /// - Returns: The person’s choice, or the safe position without a proven one.
    func read() -> Bool {
        do {
            if let bytes = defaults.data(forKey: "protected." + key) {
                guard try DecisionReceipt.matches(bytes, key: receipt) else { return safe }
                return ProtectedPreference.read(key, in: defaults) ?? safe
            }
            guard hadPlainValue, try !DecisionReceipt.exists(receipt),
                let earlier = defaults.object(forKey: key) as? Bool
            else { return safe }
            write(earlier)
            return earlier
        } catch {
            return safe
        }
    }

    /// Saves a position that the person chose.
    ///
    /// - Parameter value: The new position. If it can’t be sealed, the next launch uses the safe one.
    func write(_ value: Bool) {
        ProtectedPreference.write(value, key: key, in: defaults)
        guard let bytes = defaults.data(forKey: "protected." + key) else { return }
        do {
            try DecisionReceipt.record(bytes, key: receipt)
        } catch {
            ProtectedPreference.clear(key, in: defaults)
        }
    }

    #if DEBUG
        /// Returns to a new installation, where nobody has chosen yet.
        ///
        /// - Throws: When the Keychain keeps the receipt.
        func forget() throws {
            ProtectedPreference.clear(key, in: defaults)
            defaults.removeObject(forKey: key)
            try DecisionReceipt.remove(receipt)
        }
    #endif
}
