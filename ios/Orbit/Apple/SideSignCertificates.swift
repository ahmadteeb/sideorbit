import Foundation
import OrbitKit
import SideSign

/// Certificates on the signed-in Apple account, using the session saved at
/// sign-in. The private key never leaves the Keychain (AGENTS.md rule 1).
struct SideSignCertificates: CertificateService {
    private var p12: KeychainItem { AppleContext.p12 }
    private var p12Password: KeychainItem { AppleContext.p12Password }
    private var serial: KeychainItem { AppleContext.serial }

    func list() async throws -> [SigningCertificate] {
        let (portal, auth, team) = try await AppleContext.load()
        let ours = serial.load().flatMap { String(data: $0, encoding: .utf8) }
        let found = try await portal.fetchCertificates(for: team, session: auth.session)
        return found.map { cert in
            SigningCertificate(
                id: cert.serialNumberHex, name: cert.commonName ?? "Certificate", machineName: cert.machineName,
                expires: cert.notAfter, isThisIPhones: cert.serialNumberHex == ours && p12.load() != nil)
        }
    }

    func create() async throws -> SigningCertificate {
        try await Self.gate.run { try await createUnlocked() }
    }

    private func createUnlocked() async throws -> SigningCertificate {
        let (portal, auth, team) = try await AppleContext.load()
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
        let (portal, auth, team) = try await AppleContext.load()
        let all = try await portal.fetchCertificates(for: team, session: auth.session)
        if let target = all.first(where: { $0.serialNumberHex == id }) {
            _ = try await portal.revokeCertificate(target, for: team, session: auth.session)
        }
        // Also when Apple no longer has it: a key for a gone certificate is dead weight.
        if serial.load().flatMap({ String(data: $0, encoding: .utf8) }) == id {
            forgetStoredKey()
        }
    }

    private func forgetStoredKey() { AppleContext.forgetKey() }

    /// Orbit's key, made fresh if there is none or Apple no longer has its certificate.
    func ensureKey() async throws -> KeyStore {
        try await Self.gate.run {
            let (portal, auth, team) = try await AppleContext.load()
            if let keys = AppleContext.keyStore() {
                let at = try await portal.fetchCertificates(for: team, session: auth.session)
                if at.contains(where: { $0.serialNumberHex == keys.certificate.serialNumberHex }) { return keys }
                forgetStoredKey()
            }
            _ = try await createUnlocked()
            guard let made = AppleContext.keyStore() else { throw SigningCertificateError.notSignedIn }
            return made
        }
    }

    /// One certificate operation at a time, so two screens can't make two certificates.
    private static let gate = AsyncGate()
}

/// Runs one async job at a time, in order.
actor AsyncGate {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run<T: Sendable>(_ job: @Sendable () async throws -> T) async throws -> T {
        if busy {
            await withCheckedContinuation { waiting.append($0) }
        }
        busy = true
        defer {
            if waiting.isEmpty {
                busy = false
            } else {
                waiting.removeFirst().resume()
            }
        }
        return try await job()
    }
}
