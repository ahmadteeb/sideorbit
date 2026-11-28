import XCTest
@testable import OrbitKit

private final class MemoryPairingStore: PairingStore, @unchecked Sendable {
    var data: Data?
    var failToSave = false
    func load() -> Data? { data }
    func save(_ data: Data) throws {
        if failToSave { throw KeychainError(status: -25299) }
        self.data = data
    }
    func clear() { data = nil }
}

private func plist(_ values: [String: Any]) -> Data {
    try! PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
}

private let lockdown: [String: Any] = [
    "WiFiMACAddress": "aa:bb", "SystemBUID": "buid", "RootPrivateKey": Data([1]), "HostPrivateKey": Data([2]),
    "HostID": "host", "RootCertificate": Data([3]), "UDID": "00008110-001A2B3C4D5E6F78", "EscrowBag": Data([4]),
    "HostCertificate": Data([5]), "DeviceCertificate": Data([6]),
]

final class PairingFileCheckTests: XCTestCase {
    func testLockdownFileIsRecognised() throws {
        let info = try PairingFileCheck.validate(plist(lockdown))
        XCTAssertEqual(info, PairingInfo(kind: .lockdown, identifier: "00008110-001A2B3C4D5E6F78"))
        XCTAssertEqual(info.shortIdentifier, "0000…6F78")
    }

    func testRemotePairingFileIsRecognised() throws {
        let info = try PairingFileCheck.validate(plist(["private_key": Data([1]), "public_key": Data([2]), "identifier": "abc"]))
        XCTAssertEqual(info.kind, .remotePairing)
    }

    func testIncompleteFilesAreRefused() {
        var partial = lockdown
        partial["EscrowBag"] = nil
        XCTAssertThrowsError(try PairingFileCheck.validate(plist(partial))) { XCTAssertEqual($0 as? PairingFileError, .missingKeys) }
        XCTAssertThrowsError(try PairingFileCheck.validate(plist(["identifier": "abc"]))) { XCTAssertEqual($0 as? PairingFileError, .missingKeys) }
    }

    func testRightKeysWithTheWrongValueTypesAreRefused() {
        var junk = lockdown
        junk["EscrowBag"] = "not data"
        XCTAssertThrowsError(try PairingFileCheck.validate(plist(junk))) { XCTAssertEqual($0 as? PairingFileError, .missingKeys) }
        junk = lockdown
        junk["UDID"] = Data([1])
        XCTAssertThrowsError(try PairingFileCheck.validate(plist(junk)))
    }

    func testAPickedFileIsReadOnlyUpToTheCap() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let big = folder.appendingPathComponent("big.plist")
        try Data(count: PairingFileCheck.maxBytes + 10).write(to: big)
        XCTAssertThrowsError(try PairingFileCheck.read(big)) { XCTAssertEqual($0 as? PairingFileError, .tooLarge) }
        let exact = folder.appendingPathComponent("exact.plist")
        try Data(count: PairingFileCheck.maxBytes).write(to: exact)
        XCTAssertEqual(try PairingFileCheck.read(exact).count, PairingFileCheck.maxBytes)
    }

    func testOtherFilesAreRefused() {
        XCTAssertThrowsError(try PairingFileCheck.validate(Data("not a plist".utf8))) { XCTAssertEqual($0 as? PairingFileError, .unreadable) }
        XCTAssertThrowsError(try PairingFileCheck.validate(plist(["hello": "world"]))) { XCTAssertEqual($0 as? PairingFileError, .unreadable) }
        XCTAssertThrowsError(try PairingFileCheck.validate(Data(count: 300_000))) { XCTAssertEqual($0 as? PairingFileError, .tooLarge) }
    }
}

@MainActor
final class PairingModelTests: XCTestCase {
    func testAValidFileIsKeptAndRestored() {
        let store = MemoryPairingStore()
        let model = PairingModel(store: store)
        XCTAssertNil(model.info)
        model.importFile(plist(lockdown))
        XCTAssertEqual(model.info?.kind, .lockdown)
        XCTAssertEqual(PairingModel(store: store).info?.kind, .lockdown, "it survives a relaunch")
    }

    func testABadFileKeepsTheEarlierOne() {
        let store = MemoryPairingStore()
        let model = PairingModel(store: store)
        model.importFile(plist(lockdown))
        let before = store.data
        model.importFile(Data("nope".utf8))
        XCTAssertEqual(store.data, before)
        XCTAssertNotNil(model.info)
        XCTAssertEqual(model.errorMessage, PairingFileError.unreadable.errorDescription)
    }

    func testAFailedSaveShowsNoFile() {
        let store = MemoryPairingStore()
        store.failToSave = true
        let model = PairingModel(store: store)
        model.importFile(plist(lockdown))
        XCTAssertNil(model.info)
        XCTAssertNotNil(model.errorMessage)
    }

    func testRemoveDeletesIt() {
        let store = MemoryPairingStore()
        let model = PairingModel(store: store)
        model.importFile(plist(lockdown))
        model.remove()
        XCTAssertNil(model.info)
        XCTAssertNil(store.data)
    }
}
