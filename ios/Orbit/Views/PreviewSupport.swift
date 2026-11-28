import Foundation
import OrbitKit

extension SignInModel {
    /// A model for previews, with nothing stored in the Keychain.
    static var preview: SignInModel {
        SignInModel { url in APIClient(server: url, store: PreviewStore()) }
    }
}

private struct PreviewStore: TokenStore {
    func load() -> StoredSession? { nil }
    func save(_ session: StoredSession) throws {}
    func clear() {}
}

extension BrowseModel {
    // Not "preview": that is already a property of this model.
    static var sample: BrowseModel {
        BrowseModel(client: { nil }, sessionEnded: {})
    }
}

extension DeviceModel {
    static var preview: DeviceModel {
        DeviceModel(client: { nil }, registration: {
            DeviceRegistration(name: "iPhone", model: "iPhone16,1", iosVersion: "18.0", clientID: "preview-client")
        })
    }
}

extension AppleSignInModel {
    static func preview(_ phase: Phase) -> AppleSignInModel {
        AppleSignInModel(authenticator: PreviewApple(), vault: PreviewVault(), startingAt: phase)
    }
}

private struct PreviewApple: AppleAuthenticator {
    func signIn(
        appleID: String, password: String, ask: @escaping @Sendable (TwoFactorPrompt) async -> TwoFactorAnswer
    ) async throws -> AppleAccountInfo { throw AppleSignInCancelled() }
    func forget() {}
}

private struct PreviewVault: AppleVault {
    func load() -> AppleStored? { nil }
    func save(_ stored: AppleStored) throws {}
    func clear() {}
}

extension PairingModel {
    static var preview: PairingModel { PairingModel(store: PreviewStore()) }

    private struct PreviewStore: PairingStore {
        func load() -> Data? { nil }
        func save(_ data: Data) throws {}
        func clear() {}
    }
}

extension DeviceLinkModel {
    static var preview: DeviceLinkModel { DeviceLinkModel(link: PreviewLink()) }

    private struct PreviewLink: DeviceLink {
        func start(pairingFile: Data) async throws -> LinkProblem? { nil }
        func readiness() async -> LinkProblem? { nil }
        func stop() async {}
    }
}
