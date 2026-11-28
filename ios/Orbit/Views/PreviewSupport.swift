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

    /// A model that shows a saved file.
    static var previewWithFile: PairingModel {
        let model = PairingModel(store: PreviewStore())
        let plist: [String: Any] = ["private_key": Data([1]), "public_key": Data([2]), "identifier": "preview-pairing-id"]
        model.importFile((try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)) ?? Data())
        return model
    }

    private struct PreviewStore: PairingStore {
        func load() -> Data? { nil }
        func save(_ data: Data) throws {}
        func clear() {}
    }
}

extension DeviceLinkModel {
    static var preview: DeviceLinkModel { DeviceLinkModel(link: PreviewLink()) }

    static func preview(_ state: LinkState) -> DeviceLinkModel { DeviceLinkModel(link: PreviewLink(), startingAt: state) }

    private struct PreviewLink: DeviceLink {
        func start(pairingFile: Data) async throws -> LinkProblem? { nil }
        func readiness() async -> LinkProblem? { nil }
        func stop() async {}
    }
}
