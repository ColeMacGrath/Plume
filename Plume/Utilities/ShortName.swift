import Foundation

/// One bounded line of text that came from outside Plume.
nonisolated enum ShortName {
    /// Bounds a name and strips control characters, both when it is saved and when it is read.
    ///
    /// - Parameter text: Untrusted display text, such as a pin’s name from an older archive or the name of an app.
    /// - Returns: A single line of up to 64 Unicode scalars, or nil for a missing or blank name.
    static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let invalid = CharacterSet.controlCharacters.union(.newlines)
        var line = String.UnicodeScalarView()
        for scalar in text.unicodeScalars.prefix(64) where !invalid.contains(scalar) && !scalar.properties.isBidiControl
        {
            line.append(scalar)
        }
        let name = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}
