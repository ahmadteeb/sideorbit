import Combine
import Foundation

// The Apple ID never leaves this iPhone: it goes to Apple through
// `AppleAuthenticator` and is stored only in the Keychain (AGENTS.md rule 1).

public struct TrustedPhone: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let number: String

    public init(id: String, number: String) {
        self.id = id
        self.number = number
    }
}

/// What Apple is asking the user for.
public struct TwoFactorPrompt: Equatable, Sendable {
    public enum Mode: Equatable, Sendable { case chooseMethod, trustedDevice, sms, voice }

    public var mode: Mode
    public var phones: [TrustedPhone]
    public var activePhoneID: String?
    /// Set when the previous code was wrong.
    public var error: String?

    public init(mode: Mode, phones: [TrustedPhone] = [], activePhoneID: String? = nil, error: String? = nil) {
        self.mode = mode
        self.phones = phones
        self.activePhoneID = activePhoneID
        self.error = error
    }
}

public enum TwoFactorAnswer: Sendable, Equatable {
    case code(String)
    case trustedDevice
    case text(phoneID: String)
    case call(phoneID: String)
    case cancel
}

public struct AppleAccountInfo: Codable, Equatable, Sendable {
    public var appleID: String
    public var name: String
    public var teamID: String?

    public init(appleID: String, name: String, teamID: String?) {
        self.appleID = appleID
        self.name = name
        self.teamID = teamID
    }

    /// "a•••@example.com", so the screen doesn't show the whole address.
    public var maskedAppleID: String {
        guard let at = appleID.lastIndex(of: "@"), at > appleID.startIndex else {
            return String(appleID.prefix(1)) + "•••"
        }
        return String(appleID[appleID.startIndex]) + "•••" + appleID[at...]
    }
}

/// The user closed the verification prompt.
public struct AppleSignInCancelled: Error {
    public init() {}
}

public protocol AppleAuthenticator: Sendable {
    /// Signs in to Apple. `ask` is called when Apple wants a verification code.
    func signIn(
        appleID: String, password: String,
        ask: @escaping @Sendable (TwoFactorPrompt) async -> TwoFactorAnswer
    ) async throws -> AppleAccountInfo
    /// Removes everything the implementation stored (session, anisette state).
    func forget()
}

/// Remembered sign-in details. The password is kept only if the user allowed it.
public struct AppleStored: Equatable, Sendable {
    public var account: AppleAccountInfo
    public var password: String?

    public init(account: AppleAccountInfo, password: String?) {
        self.account = account
        self.password = password
    }
}

public protocol AppleVault: Sendable {
    func load() -> AppleStored?
    func save(_ stored: AppleStored) throws
    func clear()
}

public struct KeychainAppleVault: AppleVault {
    private let account: KeychainItem
    private let password: KeychainItem

    public init(service: String = "dev.orbitstore.Orbit.apple") {
        account = KeychainItem(service: service, account: "apple.account")
        password = KeychainItem(service: service, account: "apple.password")
    }

    public func load() -> AppleStored? {
        guard let info = account.load().flatMap({ try? JSONDecoder().decode(AppleAccountInfo.self, from: $0) }) else { return nil }
        return AppleStored(account: info, password: password.load().flatMap { String(data: $0, encoding: .utf8) })
    }

    public func save(_ stored: AppleStored) throws {
        try account.save(JSONEncoder().encode(stored.account))
        if let secret = stored.password {
            try password.save(Data(secret.utf8))
        } else {
            password.clear()
        }
    }

    public func clear() {
        account.clear()
        password.clear()
    }
}

/// State and actions of the Apple ID screen.
@MainActor
public final class AppleSignInModel: ObservableObject {
    public enum Phase: Equatable {
        case signedOut
        case working(String)
        case asking(TwoFactorPrompt)
        case signedIn(AppleAccountInfo)
    }

    @Published public private(set) var phase = Phase.signedOut
    @Published public var appleID = ""
    @Published public var password = ""
    /// Keep the password in the Keychain so refreshes can run on their own.
    @Published public var remember = true
    @Published public private(set) var errorMessage: String?
    /// Counts errors, so the same message twice is still announced twice.
    @Published public private(set) var errorCount = 0

    private let authenticator: AppleAuthenticator
    private let vault: AppleVault
    private var pending: CheckedContinuation<TwoFactorAnswer, Never>?

    /// `startingAt` is for previews; normally the vault decides.
    public init(authenticator: AppleAuthenticator, vault: AppleVault, startingAt phase: Phase? = nil) {
        self.authenticator = authenticator
        self.vault = vault
        if let phase {
            self.phase = phase
        } else if let stored = vault.load() {
            self.phase = .signedIn(stored.account)
        }
    }

    public var busy: Bool {
        if case .working = phase { return true }
        return false
    }

    public func signIn() async {
        guard phase == .signedOut else { return }
        errorMessage = nil
        let id = appleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !password.isEmpty else {
            fail("Enter your Apple ID and password.")
            return
        }
        phase = .working("Signing in to Apple…")
        let secret = password
        // Keep the typed password only as long as the attempt needs it.
        password = ""
        do {
            let account = try await authenticator.signIn(appleID: id, password: secret) { [weak self] prompt in
                guard let self else { return .cancel }
                return await self.ask(prompt)
            }
            do {
                try vault.save(AppleStored(account: account, password: remember ? secret : nil))
            } catch {
                // Apple accepted the sign-in; don't leave a session behind that the app can't show.
                authenticator.forget()
                throw error
            }
            appleID = ""
            phase = .signedIn(account)
        } catch is AppleSignInCancelled {
            phase = .signedOut
        } catch {
            phase = .signedOut
            fail((error as? LocalizedError)?.errorDescription ?? "Apple didn't accept that. Check your details and try again.")
        }
    }

    public func answer(_ answer: TwoFactorAnswer) {
        guard let pending else { return }
        self.pending = nil
        phase = .working(answer == .cancel ? "Cancelling…" : "Checking with Apple…")
        pending.resume(returning: answer)
    }

    /// The screen went away while Apple was waiting for a code.
    public func abandon() {
        if case .asking = phase { answer(.cancel) }
    }

    public func signOut() {
        authenticator.forget()
        vault.clear()
        phase = .signedOut
        errorMessage = nil
    }

    /// The password kept for automatic refreshes, if the user allowed it.
    public var savedPassword: String? { vault.load()?.password }

    private func ask(_ prompt: TwoFactorPrompt) async -> TwoFactorAnswer {
        phase = .asking(prompt)
        return await withCheckedContinuation { pending = $0 }
    }

    private func fail(_ message: String) {
        errorMessage = message
        errorCount += 1
    }
}
