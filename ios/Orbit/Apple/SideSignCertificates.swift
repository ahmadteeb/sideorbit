import Foundation
import OrbitKit
import SideSign

/// Certificates on the signed-in Apple account, using the session saved at
/// sign-in. The private key never leaves the Keychain (AGENTS.md rule 1).
struct SideSignCertificates: CertificateService {
    private static let service = "dev.orbitstore.Orbit.apple"
    private let session = KeychainItem(service: SideSignCertificates.service, account: "apple.session")
    private let p12 = KeychainItem(service: SideSignCertificates.service, account: "dev.cert.p12")
    private let p12Password = KeychainItem(service: SideSignCertificates.service, account: "dev.cert.password")
    private let serial = KeychainItem(service: SideSignCertificates.service, account: "dev.cert.serial")

    func list() async throws -> [SigningCertificate] {
        let (portal, auth, team) = try await context()
        let ours = serial.load().flatMap { String(data: $0, encoding: .utf8) }
        let found = try await portal.fetchCertificates(for: team, session: auth.session)
        return found.map { cert in
            SigningCertificate(
                id: cert.serialNumberHex, name: cert.commonName ?? "Certificate", machineName: cert.machineName,
                expires: cert.notAfter, isThisIPhones: cert.serialNumberHex == ours && p12.load() != nil)
        }
    }

    func create() async throws -> SigningCertificate {
        let (portal, auth, team) = try await context()
        let keys: KeyStore
        do {
            keys = try await portal.addCertificate(machineName: "Orbit", type: .development, to: team, session: auth.session)
        } catch DeveloperPortalError.tooManyCertificates {
            throw SigningCertificateError.limitReached
        }
        let secret = UUID().uuidString
        do {
            try p12Password.save(Data(secret.utf8))
            try serial.save(Data(keys.certificate.serialNumberHex.utf8))
            try p12.save(try keys.exportP12(password: secret))
        } catch {
            // A certificate whose key is lost still counts against the account's limit.
            forgetStoredKey()
            _ = try? await portal.revokeCertificate(keys.certificate, for: team, session: auth.session)
            throw error
        }
        return SigningCertificate(
            id: keys.certificate.serialNumberHex, name: keys.certificate.commonName ?? "Certificate", machineName: "Orbit",
            expires: keys.certificate.notAfter, isThisIPhones: true)
    }

    func revoke(_ id: String) async throws {
        let (portal, auth, team) = try await context()
        let all = try await portal.fetchCertificates(for: team, session: auth.session)
        if let target = all.first(where: { $0.serialNumberHex == id }) {
            _ = try await portal.revokeCertificate(target, for: team, session: auth.session)
        }
        // Also when Apple no longer has it: a key for a gone certificate is dead weight.
        if serial.load().flatMap({ String(data: $0, encoding: .utf8) }) == id {
            forgetStoredKey()
        }
    }

    private func forgetStoredKey() {
        p12.clear()
        p12Password.clear()
        serial.clear()
    }

    private func context() async throws -> (DeveloperPortal, AuthSession, Team) {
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
}
