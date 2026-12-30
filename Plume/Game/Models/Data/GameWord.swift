import Foundation

/// The hidden word that opens the feather game from an address field.
///
/// It isn't an address. ``WebAddress`` refuses it, and Plume registers no `plume` links with the system. So a website, a
/// link from another app, an extension and the clipboard have no way to use it. Only text that a person sends with
/// Return in one of Plume's own fields is compared with it.
nonisolated enum GameWord {
    /// Whether the text is the word and nothing else.
    ///
    /// - Parameter typed: What a person typed. Spaces around it and capital letters don't matter.
    /// - Returns: False for everything longer, such as an address that only begins with the word.
    static func matches(_ typed: String) -> Bool {
        guard typed.utf8.count <= 40 else { return false }
        return typed.trimmingCharacters(in: .whitespaces).lowercased() == "plume:play"
    }
}
