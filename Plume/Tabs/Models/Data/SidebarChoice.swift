import Foundation

/// The sidebar a person left behind, saved with its window and used for the next new one.
///
/// It holds two sizes and a width, and nothing about spaces, tabs or pages.
struct SidebarChoice: Equatable {
    /// The size at the end of the last change.
    let size: SidebarSize
    /// The size that Show Sidebar brings back.
    let last: SidebarSize
    /// The width of the full sidebar, kept while a smaller one is showing.
    let width: CGFloat

    private static let key = "sidebar"

    /// Creates a choice that always fits the design.
    ///
    /// - Parameters:
    ///   - size: The current size.
    ///   - last: The last visible size. A hidden one becomes full.
    ///   - width: The full width, moved into the allowed range.
    init(size: SidebarSize, last: SidebarSize, width: CGFloat) {
        self.size = size
        self.last = last == .hidden ? .full : last
        self.width = SidebarWidth.clamped(width)
    }

    /// Reads saved text, which may be damaged or from another version.
    ///
    /// - Parameter text: The value of ``text``.
    init?(_ text: String) {
        let parts = text.split(separator: " ")
        guard parts.count == 3, let size = SidebarSize(rawValue: String(parts[0])),
            let last = SidebarSize(rawValue: String(parts[1])), let width = Double(parts[2]), width.isFinite
        else { return nil }
        self.init(size: size, last: last, width: width)
    }

    /// The form that ``init(_:)`` reads.
    var text: String { "\(size.rawValue) \(last.rawValue) \(Int(width))" }

    /// The most recent choice in any window, which a new window starts with.
    static var recent: SidebarChoice? {
        get { UserDefaults.standard.string(forKey: key).flatMap(SidebarChoice.init) }
        set { UserDefaults.standard.set(newValue?.text, forKey: key) }
    }
}
