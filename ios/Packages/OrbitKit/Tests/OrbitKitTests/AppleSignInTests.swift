import XCTest
@testable import OrbitKit

private final class MemoryVault: AppleVault, @unchecked Sendable {
    var stored: AppleStored?
    var failToSave = false
    func load() -> AppleStored? { stored }
    func save(_ stored: AppleStored) throws {
        if failToSave { throw KeychainError(status: -25299) }
        self.stored = stored
    }
    func clear() { stored = nil }
}

private final class FakeApple: AppleAuthenticator, @unchecked Sendable {
    var prompts: [TwoFactorPrompt] = []
    var answers: [TwoFactorAnswer] = []
    var forgotten = false
    var failure: Error?
    var received: (appleID: String, password: String)?
    /// Prompts to raise, in order, before signing in.
    var script: [TwoFactorPrompt] = []

    func signIn(
        appleID: String, password: String,
        ask: @escaping @Sendable (TwoFactorPrompt) async -> TwoFactorAnswer
    ) async throws -> AppleAccountInfo {
        received = (appleID, password)
        for prompt in script {
            prompts.append(prompt)
            let answer = await ask(prompt)
            answers.append(answer)
            if answer == .cancel { throw AppleSignInCancelled() }
        }
        if let failure { throw failure }
        return AppleAccountInfo(appleID: appleID, name: "Ada Lovelace", teamID: "TEAM123456")
    }

    func forget() { forgotten = true }
}

private struct Rejected: LocalizedError {
    var errorDescription: String? { "Your Apple ID or password is incorrect." }
}

@MainActor
final class AppleSignInModelTests: XCTestCase {
    private let apple = FakeApple()
    private let vault = MemoryVault()

    private func model() -> AppleSignInModel {
        AppleSignInModel(authenticator: apple, vault: vault)
    }

    private func waitUntilAsking(_ model: AppleSignInModel) async {
        for _ in 0..<1000 {
            if case .asking = model.phase { return }
            await Task.yield()
        }
        XCTFail("never asked for a code")
    }

    func testSignInKeepsThePasswordOnlyWhenAllowed() async {
        for remember in [true, false] {
            vault.stored = nil
            let model = model()
            model.appleID = " ada@example.com "
            model.password = "hunter2"
            model.remember = remember
            await model.signIn()
            XCTAssertEqual(apple.received?.appleID, "ada@example.com")
            XCTAssertEqual(vault.stored?.password, remember ? "hunter2" : nil)
            XCTAssertEqual(vault.stored?.account.teamID, "TEAM123456")
            XCTAssertEqual(model.password, "", "the typed password is dropped once signed in")
            XCTAssertEqual(model.phase, .signedIn(vault.stored!.account))
        }
    }

    func testEmptyFieldsAreRefusedBeforeAnythingIsSent() async {
        let model = model()
        model.appleID = "ada@example.com"
        await model.signIn()
        XCTAssertNil(apple.received)
        XCTAssertEqual(model.phase, .signedOut)
        XCTAssertNotNil(model.errorMessage)
    }

    func testWrongPasswordShowsApplesReasonAndStoresNothing() async {
        apple.failure = Rejected()
        let model = model()
        model.appleID = "ada@example.com"
        model.password = "wrong"
        await model.signIn()
        XCTAssertEqual(model.phase, .signedOut)
        XCTAssertEqual(model.errorMessage, "Your Apple ID or password is incorrect.")
        XCTAssertNil(vault.stored)
        XCTAssertFalse(model.errorMessage?.contains("wrong") ?? true)
        XCTAssertEqual(model.password, "", "a failed attempt doesn't keep the password around")
    }

    func testAFailedKeychainSaveLeavesNoSessionBehind() async {
        vault.failToSave = true
        let model = model()
        model.appleID = "ada@example.com"
        model.password = "hunter2"
        await model.signIn()
        XCTAssertTrue(apple.forgotten)
        XCTAssertEqual(model.phase, .signedOut)
    }

    func testClosingTheScreenCancelsAPendingCode() async {
        apple.script = [TwoFactorPrompt(mode: .trustedDevice)]
        let model = model()
        model.appleID = "ada@example.com"
        model.password = "hunter2"
        let task = Task { await model.signIn() }
        await waitUntilAsking(model)
        model.abandon()
        await task.value
        XCTAssertEqual(apple.answers, [.cancel])
        XCTAssertEqual(model.phase, .signedOut)
    }

    func testTwoFactorCodeIsPassedBack() async {
        apple.script = [TwoFactorPrompt(mode: .trustedDevice)]
        let model = model()
        model.appleID = "ada@example.com"
        model.password = "hunter2"
        let task = Task { await model.signIn() }
        await waitUntilAsking(model)
        XCTAssertEqual(model.phase, .asking(TwoFactorPrompt(mode: .trustedDevice)))
        model.answer(.code("123456"))
        await task.value
        XCTAssertEqual(apple.answers, [.code("123456")])
        guard case .signedIn = model.phase else { return XCTFail("\(model.phase)") }
    }

    func testCancellingTheCodePromptReturnsQuietly() async {
        apple.script = [TwoFactorPrompt(mode: .sms, phones: [TrustedPhone(id: "1", number: "•• 42")], activePhoneID: "1")]
        let model = model()
        model.appleID = "ada@example.com"
        model.password = "hunter2"
        let task = Task { await model.signIn() }
        await waitUntilAsking(model)
        model.answer(.cancel)
        await task.value
        XCTAssertEqual(model.phase, .signedOut)
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(vault.stored)
    }

    func testSignOutForgetsEverything() async {
        vault.stored = AppleStored(account: AppleAccountInfo(appleID: "ada@example.com", name: "Ada", teamID: nil), password: "hunter2")
        let model = model()
        guard case .signedIn = model.phase else { return XCTFail("a stored account should restore") }
        model.signOut()
        XCTAssertTrue(apple.forgotten)
        XCTAssertNil(vault.stored)
        XCTAssertEqual(model.phase, .signedOut)
    }
}

final class AppleAccountInfoTests: XCTestCase {
    func testTheAddressIsMasked() {
        XCTAssertEqual(AppleAccountInfo(appleID: "ada@example.com", name: "", teamID: nil).maskedAppleID, "a•••@example.com")
        XCTAssertEqual(AppleAccountInfo(appleID: "+15551234", name: "", teamID: nil).maskedAppleID, "+•••")
    }
}
