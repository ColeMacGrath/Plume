import Foundation

/// One bounded emoji or a reviewed, general-purpose system symbol for an ordinary space.
nonisolated struct SpaceIcon: RawRepresentable, Codable, Hashable, Sendable {
    /// The exact value saved with the space, never used to resolve URLs or assets.
    let rawValue: String
    /// A system image name only when the value belongs to the built-in selection.
    let symbol: String?

    /// The emoji itself for controls that animate text separately from images.
    var emoji: String? { symbol == nil ? rawValue : nil }

    /// General-purpose names available on every supported platform, excluding product and service marks.
    static let symbols: [(name: String, title: LocalizedStringResource)] = [
        ("person.fill", "Person"),
        ("house.fill", "House"),
        ("briefcase.fill", "Briefcase"),
        ("graduationcap.fill", "Graduation cap"),
        ("book.fill", "Book"),
        ("heart.fill", "Heart"),
        ("star.fill", "Star"),
        ("leaf.fill", "Leaf"),
        ("sun.max.fill", "Sun"),
        ("moon.fill", "Moon"),
        ("mountain.2.fill", "Mountains"),
        ("globe.americas.fill", "Globe"),
        ("airplane", "Airplane"),
        ("bicycle", "Bicycle"),
        ("pawprint.fill", "Paw print"),
        ("music.note", "Music note"),
        ("camera.fill", "Camera"),
        ("paintpalette.fill", "Paint palette"),
        ("gamecontroller.fill", "Game controller"),
        ("cup.and.saucer.fill", "Cup"),
        ("bolt.fill", "Lightning bolt"),
        ("lightbulb.fill", "Light bulb"),
        ("hammer.fill", "Hammer"),
        ("cart.fill", "Shopping cart"),
        ("gift.fill", "Gift"),
    ]

    /// Validates the same choice at entry and when decoding untrusted metadata.
    ///
    /// - Parameter rawValue: A single emoji or a name from the built-in selection.
    init?(rawValue: String) {
        guard rawValue.utf8.count <= 64 else { return nil }
        let known = Self.symbols.contains { $0.name == rawValue }
        guard known || Self.isEmoji(rawValue) else { return nil }
        self.rawValue = rawValue
        symbol = known ? rawValue : nil
    }

    /// Recognizes a single emoji, including joined families, flags, skin tones and keycaps.
    ///
    /// - Parameter text: A proposed emoji from a keyboard or paste.
    /// - Returns: False for plain digits, text, unrelated combining marks and formatting controls.
    static func isEmoji(_ text: String) -> Bool {
        guard text.utf8.count <= 64, text.count == 1, let first = text.unicodeScalars.first,
            first.properties.isEmoji, !first.properties.isEmojiModifier
        else { return false }
        let rest = text.unicodeScalars.dropFirst()
        if first.isASCII { return rest.elementsEqual("\u{fe0f}\u{20e3}".unicodeScalars) }
        guard first.properties.isEmojiPresentation || rest.first?.value == 0xfe0f else { return false }
        if (0x1f1e6...0x1f1ff).contains(first.value) {
            return rest.count == 1 && rest.allSatisfy { (0x1f1e6...0x1f1ff).contains($0.value) }
        }
        if first.value == 0x1f3f4, rest.last?.value == 0xe007f {
            return rest.count == 6 && rest.dropLast().allSatisfy { (0xe0061...0xe007a).contains($0.value) }
        }
        var base = first
        var joined = false
        var modified = false
        for scalar in rest {
            if joined {
                guard scalar.properties.isEmoji, !scalar.isASCII, !scalar.properties.isEmojiModifier else {
                    return false
                }
                base = scalar
                joined = false
                modified = false
            } else if scalar.value == 0x200d {
                joined = true
            } else if !modified
                && (scalar.value == 0xfe0f
                    || (scalar.properties.isEmojiModifier && base.properties.isEmojiModifierBase))
            {
                modified = true
            } else {
                return false
            }
        }
        return !joined
    }
}
