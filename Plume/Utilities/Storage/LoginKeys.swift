import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The key pair that seals saved passwords.
///
/// Anyone holding the public half can seal. Only the private half opens, after the person proves they are there.
nonisolated protocol LoginKeys: Sendable {
    /// Creates a pair for one space.
    ///
    /// - Returns: The private half in a form only its owner can use, and the public half.
    /// - Throws: An error when this Mac can't protect a key.
    func create() throws -> (handle: Data, publicKey: Data)

    /// Reads the public half from the private one, without asking the person.
    ///
    /// - Parameter handle: The private half from ``create()``.
    /// - Returns: The public half that belongs to it.
    /// - Throws: An error when another Mac made the key.
    func publicKey(of handle: Data) throws -> Data

    /// Recovers the secret for one password.
    ///
    /// - Parameters:
    ///   - encapsulated: The sealed secret stored beside the password.
    ///   - handle: The private half from ``create()``.
    ///   - reason: What the system panel says the password is for.
    /// - Returns: The secret.
    /// - Throws: An error after a refusal, or when another Mac made the key.
    func open(_ encapsulated: Data, handle: Data, reason: String) async throws -> SymmetricKey

    /// Checks that the Mac's owner is there, without opening anything.
    ///
    /// - Parameter reason: What the system panel says this is for.
    /// - Returns: False after a refusal or when the Mac has no password.
    func verify(_ reason: String) async -> Bool
}

/// Keeps the private half inside the Secure Enclave, behind Touch ID or the Mac's password.
///
/// ML-KEM-768 resists attacks by quantum computers. The key can't leave this Mac.
nonisolated struct EnclaveLoginKeys: LoginKeys {
    func create() throws -> (handle: Data, publicKey: Data) {
        guard SecureEnclave.isAvailable,
            let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], nil)
        else { throw LocalStorage.Failure.keyUnavailable }
        let key = try SecureEnclave.MLKEM768.PrivateKey(accessControl: access)
        return (key.dataRepresentation, key.publicKey.rawRepresentation)
    }

    func publicKey(of handle: Data) throws -> Data {
        try SecureEnclave.MLKEM768.PrivateKey(dataRepresentation: handle).publicKey.rawRepresentation
    }

    func verify(_ reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
    }

    func open(_ encapsulated: Data, handle: Data, reason: String) async throws -> SymmetricKey {
        try await withCheckedThrowingContinuation { reply in
            // The enclave blocks its thread while the system panel is open.
            DispatchQueue.global(qos: .userInitiated).async {
                reply.resume(
                    with: Result {
                        let person = LAContext()
                        person.localizedReason = reason
                        return try SecureEnclave.MLKEM768.PrivateKey(
                            dataRepresentation: handle, authenticationContext: person
                        ).decapsulate(encapsulated)
                    })
            }
        }
    }
}

#if DEBUG
    /// A software pair for tests, which never opens a system panel.
    nonisolated struct FakeLoginKeys: LoginKeys {
        /// Whether the pretend person refuses.
        var refuses = false

        func verify(_ reason: String) async -> Bool { !refuses }

        func create() throws -> (handle: Data, publicKey: Data) {
            let key = try MLKEM768.PrivateKey()
            return (key.integrityCheckedRepresentation, key.publicKey.rawRepresentation)
        }

        func publicKey(of handle: Data) throws -> Data {
            try MLKEM768.PrivateKey(integrityCheckedRepresentation: handle).publicKey.rawRepresentation
        }

        func open(_ encapsulated: Data, handle: Data, reason: String) async throws -> SymmetricKey {
            guard !refuses else { throw LAError(.userCancel) }
            return try MLKEM768.PrivateKey(integrityCheckedRepresentation: handle).decapsulate(encapsulated)
        }
    }
#endif
