import SwiftUI

/// The name and password fields of a sign-in question, where macOS can insert a login from Passwords.
struct SignInFields: View {
    /// The name the person types.
    @Binding var name: String
    /// The password the person types.
    @Binding var password: String
    /// Whether the website has a name field.
    var asksName = true
    /// Whether the website has a password field.
    var asksPassword = true
    @Environment(\.isEnabled) private var enabled
    private enum Field { case name, password }
    @FocusState private var focus: Field?

    var body: some View {
        VStack(spacing: Theme.gap) {
            if asksName {
                TextField("Username", text: $name)
                    .textContentType(.username)
                    .focused($focus, equals: .name)
                    .accessibilityLabel("Username")
            }
            if asksPassword {
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .accessibilityLabel("Password")
            }
        }
        .textFieldStyle(.roundedBorder)
        .autocorrectionDisabled()
        // The card stays disabled while it appears, and a disabled field can't take the keyboard.
        .onChange(of: enabled, initial: true) {
            if enabled { focus = asksName ? .name : .password }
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
