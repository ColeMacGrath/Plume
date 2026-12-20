import SwiftUI

/// The start page column and backdrop hosting the magnifying shelf.
struct ShelfStage: View {
    /// State and input handler forwarded to the shelf row.
    let model: ShelfModel
    /// Focus binding forwarded to the shelf row.
    var isShelfFocused: FocusState<Bool>.Binding

    var body: some View {
        ZStack {
            ShelfBackdrop()
            ZStack(alignment: .bottom) {
                ShelfHeader().frame(maxHeight: .infinity, alignment: .top)
                ShelfRow(model: model, isFocused: isShelfFocused)
            }
            .frame(width: 748, height: 381)
        }
    }
}
