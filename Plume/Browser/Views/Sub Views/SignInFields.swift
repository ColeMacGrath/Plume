import SwiftUI

/// The name and password fields of a password-protected site's question.
struct SignInFields: View {
    /// The name the person types.
    @Binding var name: String
    /// The password the person types.
    @Binding var password: String
    @Environment(\.isEnabled) private var enabled
    @FocusState private var naming: Bool

    var body: some View {
        VStack(spacing: Theme.gap) {
            TextField("Username", text: $name)
                .textContentType(.username)
                .focused($naming)
                .accessibilityLabel("Username")
            SecureField("Password", text: $password)
                .textContentType(.password)
                .accessibilityLabel("Password")
        }
        .textFieldStyle(.roundedBorder)
        .autocorrectionDisabled()
        // The card stays disabled while it appears, and a disabled field can't take the keyboard.
        .onChange(of: enabled, initial: true) {
            if enabled { naming = true }
        }
    }
}

#if DEBUG
    #Preview("Empty") {
        SignInFields(name: .constant(""), password: .constant(""))
            .padding()
    }
    #Preview("Filled") {
        SignInFields(name: .constant("reader"), password: .constant("offline"))
            .padding()
    }
#endif
