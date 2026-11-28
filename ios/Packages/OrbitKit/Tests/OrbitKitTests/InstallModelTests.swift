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
        try IPAArchiveCheck.validate(names.map { ($0, size) })
    }

    func testAnOrdinaryIPAPasses() throws {
        try check(["Payload/", "Payload/App.app/", "Payload/App.app/Info.plist", "Payload/App.app/App"])
    }

    func testPathsThatEscapeTheFolderAreRefused() {
        for bad in ["Payload/../../x", "../x", "/etc/passwd", "Payload/App.app/..", "Payload\\App.app/x"] {
            XCTAssertThrowsError(try check(["Payload/App.app/Info.plist", bad]), bad) { XCTAssertEqual($0 as? InstallFailure, .notAnApp) }
        }
    }

    func testNamesThatMerelyContainDotsAreFine() throws {
        try check(["Payload/App.app/Info.plist", "Payload/App.app/lib..so", "Payload/App.app/a..b/c"])
    }

    func testAnArchiveWithoutAnAppIsRefused() {
        XCTAssertThrowsError(try check(["readme.txt"])) { XCTAssertEqual($0 as? InstallFailure, .notAnApp) }
        XCTAssertThrowsError(try IPAArchiveCheck.validate([])) { XCTAssertEqual($0 as? InstallFailure, .notAnApp) }
    }

    func testAZipBombIsRefused() {
        XCTAssertThrowsError(try IPAArchiveCheck.validate([
            ("Payload/App.app/Info.plist", 1), ("Payload/App.app/big", IPAArchiveCheck.maxUncompressedBytes + 1),
        ])) { XCTAssertEqual($0 as? InstallFailure, .tooBig) }
    }
}
