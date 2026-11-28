import XCTest
@testable import OrbitKit

private final class MemoryApps: InstalledAppStore, @unchecked Sendable {
    var apps: [InstalledApp] = []
    func load() -> [InstalledApp] { apps }
    func save(_ apps: [InstalledApp]) throws { self.apps = apps }
}

private final class FakeInstaller: AppInstaller, @unchecked Sendable {
    var error: Error?
    var installs = 0
    func install(_ app: AltSource.App, step: @escaping @Sendable (InstallStep) -> Void) async throws -> InstalledApp {
        installs += 1
        for s in InstallStep.allCases { step(s) }
        if let error { throw error }
        return InstalledApp(
            bundleID: app.bundleID, installedBundleID: app.bundleID + ".TEAM", name: app.name, version: app.version,
            downloadURL: app.downloadURL, installedAt: Date(), expires: Date().addingTimeInterval(7 * 86400))
    }
    func remove(_ app: InstalledApp) async throws {}
}

private let sample = AltSource.App(
    bundleID: "com.example.app", name: "Example", developer: nil, summary: nil, version: "1.0", size: nil,
    minOSVersion: nil, downloadURL: URL(string: "https://example.com/app.ipa")!, entitlements: [], privacyKeys: [])

@MainActor
final class InstallModelTests: XCTestCase {
    func testInstallRecordsTheApp() async {
        let store = MemoryApps()
        let model = InstallModel(installer: FakeInstaller(), store: store, linkState: { .ready })
        await model.install(sample)
        guard case .done(let app) = model.state else { return XCTFail("\(model.state)") }
        XCTAssertEqual(app.installedBundleID, "com.example.app.TEAM")
        XCTAssertEqual(store.apps.map(\.bundleID), ["com.example.app"])
        XCTAssertNotNil(model.installedApp(bundleID: "com.example.app"))
    }

    func testReinstallingReplacesTheRecord() async {
        let store = MemoryApps()
        let model = InstallModel(installer: FakeInstaller(), store: store, linkState: { .ready })
        await model.install(sample)
        await model.install(sample)
        XCTAssertEqual(store.apps.count, 1)
    }

    func testNothingStartsUntilTheDeviceIsReady() async {
        let installer = FakeInstaller()
        let model = InstallModel(installer: installer, store: MemoryApps(), linkState: { .problem(LinkProblem(.vpnOff)) })
        await model.install(sample)
        XCTAssertEqual(installer.installs, 0)
        guard case .failed(let message) = model.state else { return XCTFail() }
        XCTAssertTrue(message.contains("LocalDevVPN"))

        let connecting = InstallModel(installer: installer, store: MemoryApps(), linkState: { .connecting })
        await connecting.install(sample)
        XCTAssertEqual(installer.installs, 0)
    }

    func testFailuresExplainThemselves() async {
        let installer = FakeInstaller()
        installer.error = InstallFailure.appIDLimit
        let store = MemoryApps()
        let model = InstallModel(installer: installer, store: store, linkState: { .ready })
        await model.install(sample)
        guard case .failed(let message) = model.state else { return XCTFail() }
        XCTAssertEqual(message, InstallFailure.appIDLimit.errorDescription)
        XCTAssertTrue(store.apps.isEmpty)
    }

    func testRemovingForgetsTheAppOnlyAfterThePhoneRemovedIt() async {
        let store = MemoryApps()
        let installer = FakeInstaller()
        let model = InstallModel(installer: installer, store: store, linkState: { .ready })
        await model.install(sample)
        let app = model.installed[0]
        XCTAssertEqual(model.slotsUsed, 1)
        let problem = await model.remove(app)
        XCTAssertNil(problem)
        XCTAssertTrue(model.installed.isEmpty)
        XCTAssertTrue(store.apps.isEmpty)
    }

    func testAFailedRemoveKeepsTheRecord() async {
        final class Failing: AppInstaller, @unchecked Sendable {
            func install(_ app: AltSource.App, step: @escaping @Sendable (InstallStep) -> Void) async throws -> InstalledApp { throw InstallFailure.downloadFailed }
            func remove(_ app: InstalledApp) async throws { throw InstallFailure.other("nope") }
        }
        let store = MemoryApps()
        let app = InstalledApp(bundleID: "a", installedBundleID: "a.T", name: "A", version: nil, downloadURL: sample.downloadURL, installedAt: Date(), expires: Date())
        store.apps = [app]
        let model = InstallModel(installer: Failing(), store: store, linkState: { .ready })
        let problem = await model.remove(app)
        XCTAssertEqual(problem, "nope")
        XCTAssertEqual(model.installed, [app])
    }

    func testRemovingNeedsTheDeviceToo() async {
        let store = MemoryApps()
        let app = InstalledApp(bundleID: "a", installedBundleID: "a.T", name: "A", version: nil, downloadURL: sample.downloadURL, installedAt: Date(), expires: Date())
        store.apps = [app]
        let model = InstallModel(installer: FakeInstaller(), store: store, linkState: { .problem(LinkProblem(.vpnOff)) })
        let problem = await model.remove(app)
        XCTAssertNotNil(problem)
        XCTAssertEqual(model.installed, [app])
    }

    func testAnUnreadableRecordFileIsKeptNotOverwritten() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let kept = url.appendingPathExtension("unreadable")
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: kept) }
        try Data("not json".utf8).write(to: url)
        XCTAssertTrue(FileInstalledAppStore(url: url).load().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
    }

    func testFileStoreRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = FileInstalledAppStore(url: url)
        XCTAssertTrue(store.load().isEmpty)
        let app = InstalledApp(
            bundleID: "a", installedBundleID: "a.T", name: "A", version: nil, downloadURL: sample.downloadURL,
            installedAt: Date(timeIntervalSince1970: 1_700_000_000), expires: Date(timeIntervalSince1970: 1_700_600_000))
        try store.save([app])
        XCTAssertEqual(store.load(), [app])
    }
}

final class IPAArchiveCheckTests: XCTestCase {
    private func check(_ names: [String], size: Int64 = 10) throws {
        try IPAArchiveCheck.validate(names.map { IPAEntry(name: $0, size: size) })
    }

    private let ordinary = ["Payload/", "Payload/App.app/", "Payload/App.app/Info.plist", "Payload/App.app/App"]

    func testAnOrdinaryIPAPasses() throws {
        try check(ordinary)
    }

    func testPathsThatEscapeTheFolderAreRefused() {
        for bad in ["Payload/../../x", "../x", "/etc/passwd", "Payload/App.app/..", "Payload\\App.app/x"] {
            XCTAssertThrowsError(try check(ordinary + [bad]), bad) { XCTAssertEqual($0 as? InstallFailure, .notAnApp) }
        }
    }

    func testNamesThatMerelyContainDotsAreFine() throws {
        try check(ordinary + ["Payload/App.app/lib..so", "Payload/App.app/a..b/c"])
    }

    func testSymlinksAreRefused() {
        XCTAssertThrowsError(try IPAArchiveCheck.validate(
            ordinary.map { IPAEntry(name: $0, size: 1) } + [IPAEntry(name: "Payload/App.app/link", size: 5, isSymlink: true)]
        )) { XCTAssertEqual($0 as? InstallFailure, .notAnApp) }
    }

    func testDuplicateNamesAreRefusedEvenWhenOnlyTheCaseDiffers() {
        XCTAssertThrowsError(try check(ordinary + ["Payload/App.app/APP"])) { XCTAssertEqual($0 as? InstallFailure, .notAnApp) }
        XCTAssertThrowsError(try check(ordinary + ["Payload/App.app/App"])) { XCTAssertEqual($0 as? InstallFailure, .notAnApp) }
    }

    func testNegativeSizesAreRefused() {
        XCTAssertThrowsError(try IPAArchiveCheck.validate(
            ordinary.map { IPAEntry(name: $0, size: 1) } + [IPAEntry(name: "Payload/App.app/x", size: -5)]
        )) { XCTAssertEqual($0 as? InstallFailure, .notAnApp) }
    }

    func testOnlyOneAppWithItsInfoPlistIsAccepted() {
        XCTAssertThrowsError(try check(["readme.txt"])) { XCTAssertEqual($0 as? InstallFailure, .notAnApp) }
        XCTAssertThrowsError(try IPAArchiveCheck.validate([])) { XCTAssertEqual($0 as? InstallFailure, .notAnApp) }
        XCTAssertThrowsError(try check(ordinary + ["Payload/Other.app/Info.plist"])) { XCTAssertEqual($0 as? InstallFailure, .notAnApp) }
        XCTAssertThrowsError(try check(["Payload/App.app/Deep/Info.plist"])) { XCTAssertEqual($0 as? InstallFailure, .notAnApp) }
    }

    func testAZipBombIsRefused() {
        XCTAssertThrowsError(try IPAArchiveCheck.validate(
            ordinary.map { IPAEntry(name: $0, size: 1) } + [IPAEntry(name: "Payload/App.app/big", size: IPAArchiveCheck.maxUncompressedBytes + 1)]
        )) { XCTAssertEqual($0 as? InstallFailure, .tooBig) }
    }
}

final class BundleIDCheckTests: XCTestCase {
    func testTheListedIDIsAccepted() throws {
        try BundleIDCheck.validate(inApp: "com.example.app", listed: "com.example.app", orbit: "dev.orbitstore.Orbit")
    }

    func testAnIDThatDiffersFromTheSourceIsRefused() {
        XCTAssertThrowsError(try BundleIDCheck.validate(inApp: "com.evil.app", listed: "com.example.app", orbit: "dev.orbitstore.Orbit"))
    }

    func testOrbitsOwnIDAndItsChildrenAreRefusedEvenIfTheSourceListsThem() {
        for id in ["dev.orbitstore.Orbit", "DEV.ORBITSTORE.ORBIT", "dev.orbitstore.Orbit.widget", "dev.orbitstore.Orbit.TEAM"] {
            XCTAssertThrowsError(try BundleIDCheck.validate(inApp: id, listed: id, orbit: "dev.orbitstore.Orbit"), id)
        }
    }
}
