import Combine
import Foundation

/// A development certificate on the user's Apple account.
public struct SigningCertificate: Equatable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var machineName: String?
    public var expires: Date?
    /// Orbit holds its private key, so it can sign with it.
    public var isThisIPhones: Bool

    public init(id: String, name: String, machineName: String?, expires: Date?, isThisIPhones: Bool) {
        self.id = id
        self.name = name
        self.machineName = machineName
        self.expires = expires
        self.isThisIPhones = isThisIPhones
    }
}

public enum SigningCertificateError: Error, Equatable, LocalizedError {
    case notSignedIn
    case sessionExpired
    /// Apple caps development certificates per account.
    case limitReached

    public var errorDescription: String? {
        switch self {
        case .notSignedIn: "Sign in to Apple first."
        case .sessionExpired: "Your Apple session ended. Sign out of Apple ID in Settings and sign in again."
        case .limitReached: "Your Apple ID already has the most certificates it can have. Remove one below to make room."
        }
    }
}

public protocol CertificateService: Sendable {
    func list() async throws -> [SigningCertificate]
    /// Makes a certificate and keeps its private key in the Keychain.
    func create() async throws -> SigningCertificate
    /// Revokes at Apple. If it is this iPhone's, the stored key goes too.
    func revoke(_ id: String) async throws
}

@MainActor
public final class CertificatesModel: ObservableObject {
    @Published public private(set) var certificates: [SigningCertificate] = []
    @Published public private(set) var loaded = false
    @Published public private(set) var activity: String?
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var errorCount = 0
    /// Set by `askToRevoke`; the screen shows a confirmation naming it.
    @Published public var pendingRevoke: SigningCertificate?

    private let service: CertificateService

    public init(service: CertificateService) {
        self.service = service
    }

    public var hasOurs: Bool { certificates.contains { $0.isThisIPhones } }
    public var busy: Bool { activity != nil }

    public func load() async {
        guard !busy else { return }
        await run("Loading certificates…") { self.certificates = try await self.service.list() }
        loaded = true
    }

    public func create() async {
        guard !busy, !hasOurs else { return }
        await run("Creating a certificate…") {
            _ = try await self.service.create()
            self.certificates = try await self.service.list()
        }
    }

    public func askToRevoke(_ certificate: SigningCertificate) {
        pendingRevoke = certificate
    }

    public func confirmRevoke() async {
        guard let target = pendingRevoke, !busy else { return }
        pendingRevoke = nil
        await run("Removing the certificate…") {
            try await self.service.revoke(target.id)
            self.certificates = try await self.service.list()
        }
    }

    private func run(_ message: String, _ work: () async throws -> Void) async {
        errorMessage = nil
        activity = message
        defer { activity = nil }
        do {
            try await work()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "Apple didn't answer. Try again."
            errorCount += 1
        }
    }
}
