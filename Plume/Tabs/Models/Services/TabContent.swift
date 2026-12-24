/// The page operations needed to manage tab lifetime.
protocol TabContent: AnyObject {
    /// Unsubmitted text to carry across a retry within this tab.
    var draft: String { get set }

    /// The current page location and loading state.
    var navigation: PageNavigation { get }

    /// Checks current activity and prepares a transferable state.
    ///
    /// - Parameter allowPicture: Whether this window permits snapshots.
    /// - Returns: A safe handoff, or nil if the page must stay awake.
    func prepareForSleep(allowPicture: Bool) async -> PageRestoration?

    /// Yields keyboard input before another visible tab takes ownership of the address.
    ///
    /// - Returns: Whether the outgoing document can no longer receive typed characters.
    func relinquishInput() -> Bool

    /// Gives keyboard input to the visible document unless a control in its window has it.
    func takeInput()

    /// Releases the live document.
    func close()
}
