import AnisetteKit
import Foundation
import OrbitKit
import SideSign

/// Signs in to Apple with SideSign. Credentials go to Apple only; the Orbit
/// server sees anisette requests and nothing else (AGENTS.md rule 1).
///
/// Never call `SideSignLogging.setLogging(true)`: its verbose log prints the
/// Apple ID and the session token (D42).
struct SideSignAuthenticator: AppleAuthenticator {
    /// The signed-in Orbit client, whose token the anisette gateway needs.
    let orbit: @MainActor @Sendable () -> APIClient?

    private static let service = "dev.orbitstore.Orbit.apple"
    private let session = KeychainItem(service: SideSignAuthenticator.service, account: "apple.session")
    private let adiBlob = KeychainItem(service: SideSignAuthenticator.service, account: "anisette.adi")
    private let clientID = KeychainItem(service: SideSignAuthenticator.service, account: "anisette.clientId")

    struct NotSignedInToOrbit: LocalizedError {
        var errorDescription: String? { "Sign in to Orbit first." }
    }

    func signIn(
        appleID: String, password: String,
        ask: @escaping @Sendable (TwoFactorPrompt) async -> TwoFactorAnswer
    ) async throws -> AppleAccountInfo {
        guard let client = await orbit() else { throw NotSignedInToOrbit() }
        let anisette = try await anisetteData(through: client)
        let portal = DeveloperPortal()
        let authenticated: AuthSession
        do {
            authenticated = try await portal.authenticate(
                appleID: appleID, password: password, anisetteData: anisette, xcodeVersion: "26.0",
                verificationHandler: { request in Self.response(to: await ask(Self.prompt(for: request))) })
        } catch DeveloperPortalError.userCancelled {
            throw AppleSignInCancelled()
        }
        try session.save(JSONEncoder().encode(authenticated))
        // The team ID is shown in Settings; the sign-in is fine without it.
        let teams = try? await portal.fetchTeams(for: authenticated.account, session: authenticated.session)
        return AppleAccountInfo(
            appleID: authenticated.account.appleID, name: authenticated.account.name, teamID: teams?.first?.identifier)
    }

    func forget() {
        // The certificate stays valid at Apple until it is revoked there.
        for name in ["dev.cert.p12", "dev.cert.password", "dev.cert.serial"] {
            KeychainItem(service: SideSignAuthenticator.service, account: name).clear()
        }
        session.clear()
        adiBlob.clear()
        clientID.clear()
    }

    private func anisetteData(through orbit: APIClient) async throws -> AnisetteData {
        let server = await orbit.server
        let provider = OrbitAnisetteProvider(
            base: server.appendingPathComponent("anisette"), token: { try await orbit.freshAccessToken() })
        let folder = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("anisette", isDirectory: true)
        let anisette = try AnisetteClient(provisioningDir: folder, provider: provider)
        let (headers, newBlob) = try await anisette.getAnisetteData(
            identifier: try identifier(), storage: .memory(existingBlob: adiBlob.load()))
        if let newBlob { try adiBlob.save(newBlob) }
        return try AnisetteDataManager.validateAndCreateAnisetteData(from: headers)
    }

    /// One per installation, kept with the provisioning it belongs to.
    private func identifier() throws -> UUID {
        if let data = clientID.load(), let text = String(data: data, encoding: .utf8), let id = UUID(uuidString: text) {
            return id
        }
        let id = UUID()
        try clientID.save(Data(id.uuidString.utf8))
        return id
    }

    private static func prompt(for request: TwoFactorRequest) -> TwoFactorPrompt {
        func phones(_ list: [TrustedPhoneNumber]) -> [TrustedPhone] { list.map { TrustedPhone(id: $0.id, number: $0.number) } }
        switch request {
        case .selectDeliveryMethod(_, let list):
            return TwoFactorPrompt(mode: .chooseMethod, phones: phones(list))
        case .trustedDevice(let error):
            return TwoFactorPrompt(mode: .trustedDevice, error: error)
        case .sms(let list, let active, let error):
            return TwoFactorPrompt(mode: .sms, phones: phones(list), activePhoneID: active, error: error)
        case .voice(let list, let active, let error):
            return TwoFactorPrompt(mode: .voice, phones: phones(list), activePhoneID: active, error: error)
        }
    }

    private static func response(to answer: TwoFactorAnswer) -> TwoFactorResponse {
        switch answer {
        case .code(let code): return .verificationCode(code)
        case .trustedDevice: return .requestTrustedDevice
        case .text(let id): return .requestSMS(phoneID: id)
        case .call(let id): return .requestVoice(phoneID: id)
        case .cancel: return .cancel
        }
    }
}
