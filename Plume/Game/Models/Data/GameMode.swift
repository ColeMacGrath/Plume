/// What a game may leave on the device.
nonisolated enum GameMode: String, Codable, Identifiable {
    /// The waiting game and the best score stay for the next time.
    case saved
    /// Nothing is read or written, for private browsing.
    case forgotten

    /// The mode itself.
    var id: Self { self }
}
