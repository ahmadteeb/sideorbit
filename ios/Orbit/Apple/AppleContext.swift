import Foundation
import OrbitKit
import SideSign

/// The signed-in Apple session and the certificate key, both from the Keychain.
enum AppleContext {
    static let service = "dev.orbitstore.Orbit.apple"
    static let session = KeychainItem(service: service, account: "apple.session")
    static let p12 = KeychainItem(service: service, account: "dev.cert.p12")
    static let p12Password = KeychainItem(service: service, account: "dev.cert.password")
    static let serial = KeychainItem(service: service, account: "dev.cert.serial")

    static func load() async throws -> (portal: DeveloperPortal, auth: AuthSession, team: Team) {
        guard let data = session.load(), let auth = try? JSONDecoder().decode(AuthSession.self, from: data) else {
            throw SigningCertificateError.notSignedIn
        }
        guard auth.session.isValid else { throw SigningCertificateError.sessionExpired }
        let portal = DeveloperPortal()
        guard let team = try await portal.fetchTeams(for: auth.account, session: auth.session).first else {
            throw DeveloperPortalError.noTeams
        }
        return (portal, auth, team)
    }

    /// Orbit's own certificate and key, if it has one.
    static func keyStore() -> KeyStore? {
        guard let data = p12.load(), let secret = p12Password.load().flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
        return try? KeyStore(p12Data: data, password: secret)
    }

    static func forgetKey() {
        p12.clear()
        p12Password.clear()
        serial.clear()
    }
}
