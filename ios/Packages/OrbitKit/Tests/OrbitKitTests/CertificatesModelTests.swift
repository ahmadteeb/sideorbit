import XCTest
@testable import OrbitKit

private final class FakeCertificates: CertificateService, @unchecked Sendable {
    var certs: [SigningCertificate]
    var createError: Error?
    var revoked: [String] = []

    init(_ certs: [SigningCertificate] = []) { self.certs = certs }

    func list() async throws -> [SigningCertificate] { certs }
    func create() async throws -> SigningCertificate {
        if let createError { throw createError }
        let made = SigningCertificate(id: "NEW", name: "Orbit", machineName: "Orbit", expires: nil, isThisIPhones: true)
        certs.append(made)
        return made
    }
    func revoke(_ id: String) async throws {
        revoked.append(id)
        certs.removeAll { $0.id == id }
    }
}

private func cert(_ id: String, ours: Bool = false) -> SigningCertificate {
    SigningCertificate(id: id, name: "iOS Development: Ada (\(id))", machineName: nil, expires: nil, isThisIPhones: ours)
}

@MainActor
final class CertificatesModelTests: XCTestCase {
    func testCreateAddsOurCertificateOnce() async {
        let service = FakeCertificates()
        let model = CertificatesModel(service: service)
        await model.load()
        XCTAssertFalse(model.hasOurs)
        await model.create()
        XCTAssertTrue(model.hasOurs)
        await model.create()
        XCTAssertEqual(service.certs.count, 1, "an existing certificate is reused, not duplicated")
    }

    func testTheLimitIsExplainedWithAWayOut() async {
        let service = FakeCertificates([cert("A"), cert("B")])
        service.createError = SigningCertificateError.limitReached
        let model = CertificatesModel(service: service)
        await model.load()
        await model.create()
        XCTAssertEqual(model.errorMessage, SigningCertificateError.limitReached.errorDescription)
        XCTAssertEqual(model.certificates.count, 2)
    }

    func testRevokingNeedsAConfirmationThatNamesIt() async {
        let service = FakeCertificates([cert("A"), cert("B", ours: true)])
        let model = CertificatesModel(service: service)
        await model.load()
        model.askToRevoke(model.certificates[0])
        XCTAssertEqual(model.pendingRevoke?.id, "A")
        XCTAssertTrue(service.revoked.isEmpty, "nothing is removed before the user confirms")
        await model.confirmRevoke()
        XCTAssertEqual(service.revoked, ["A"])
        XCTAssertNil(model.pendingRevoke)
        XCTAssertEqual(model.certificates.map(\.id), ["B"])
    }

    func testDecliningRemovesNothing() async {
        let service = FakeCertificates([cert("A")])
        let model = CertificatesModel(service: service)
        await model.load()
        model.askToRevoke(model.certificates[0])
        model.pendingRevoke = nil
        await model.confirmRevoke()
        XCTAssertTrue(service.revoked.isEmpty)
    }
}
