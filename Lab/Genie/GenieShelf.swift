import CoreGraphics

/// Where the icons are, with one of them magnified as if the pointer were on it.
///
/// It stands still: the moving one is step 1.4. The numbers are the approved ones from `Design/measurements`.
struct GenieShelf: Equatable {
    /// The glass plate behind the icons.
    let plate: CGRect
    /// The icons, in the order of the sites.
    let icons: [CGRect]

    /// The width of the column with the name, the search bar and the shelf.
    static let width = 748.0
    /// The height of that column.
    static let height = 381.0

    /// Places the icons on a start page.
    ///
    /// - Parameters:
    ///   - count: How many icons there are.
    ///   - magnified: The icon under the pointer.
    ///   - size: The size of the start page.
    init(count: Int, magnified: Int, size: CGSize) {
        let rest = 62.0, gap = 14.0, reach = 176.0
        let start = (Self.width - Double(count) * rest - Double(count - 1) * gap) / 2
        let pointer = start + Double(magnified) * (rest + gap) + rest / 2
        let sizes = (0..<count).map { index in
            let distance = abs(pointer - (start + Double(index) * (rest + gap) + rest / 2))
            return rest + (distance < reach ? 46 * pow(cos(.pi * distance / (2 * reach)), 2) : 0)
        }
        let column = CGPoint(x: (size.width - Self.width) / 2, y: (size.height - Self.height) / 2)
        let floor = column.y + Self.height - 21
        var left = column.x + pointer - sizes[magnified] / 2 - sizes[..<magnified].reduce(0) { $0 + $1 + gap }
        let first = left
        icons = sizes.map { side in
            defer { left += side + gap }
            return CGRect(x: left, y: floor - side, width: side, height: side)
        }
        plate = CGRect(x: first - 18, y: floor - 79, width: left - gap - first + 36, height: 100)
    }
}
