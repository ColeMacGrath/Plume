/// An application in the shared Applications folder and its signing identity.
nonisolated struct LinkBrowser: Hashable, Codable, Sendable {
    /// The bundle's filename with no extension.
    let name: String
    /// The identifier from the validated signature.
    let identifier: String
    /// The team from the validated signature or the platform identity.
    let team: String

    /// Whether every stored component can safely be used as a local identity.
    var valid: Bool {
        !name.isEmpty && name.utf8.count <= 80 && name.first != "."
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || " .-_".contains($0)) }
            && !identifier.isEmpty && identifier.utf8.count <= 200
            && identifier.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-".contains($0)) }
            && (team == "Apple"
                || team.utf8.count == 10 && team.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) })
    }
}
