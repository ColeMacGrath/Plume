import SwiftUI

extension View {
    /// Confirms the exact authority before saving an HTTP exception in the current space.
    ///
    /// - Parameters:
    ///   - site: The pending host and port, cleared when the alert closes.
    ///   - space: The name of the space, when the window shows something else.
    ///   - confirm: Revalidates the selection and saves only the displayed authority.
    /// - Returns: This view with a native confirmation alert.
    func confirmHTTPException(
        _ site: Binding<String?>, in space: String? = nil, confirm: @escaping (String) -> Void
    ) -> some View {
        let visible = Binding(get: { site.wrappedValue != nil }, set: { if !$0 { site.wrappedValue = nil } })
        let title = space.map { Text("Add HTTP exception in \($0)?") } ?? Text("Add HTTP exception?")
        return alert(title, isPresented: visible, presenting: site.wrappedValue) { authority in
            Button("Cancel", role: .cancel) {}
            Button("Add Exception", role: .destructive) { confirm(authority) }
        } message: { authority in
            if let url = URL(string: "https://" + authority), HTTPDestination.privateIPv4(url) {
                Text(
                    "Plume won’t ask again when you type HTTP for \(authority) in this space. JavaScript and redirects on this address and port are allowed. Another network may have a different device here. Others on the network can read or change the page and see what you type."
                )
            } else {
                Text(
                    "Plume won’t ask again for \(authority) in this space. Anyone on the network can read or change HTTP pages. The same address can belong to a different device on another network. Never enter passwords."
                )
            }
        }
    }
}
