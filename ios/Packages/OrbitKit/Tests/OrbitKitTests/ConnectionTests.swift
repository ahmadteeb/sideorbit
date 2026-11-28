import XCTest
@testable import OrbitKit

final class VPNProbeTests: XCTestCase {
    func testAnIPv4TunnelCounts() {
        XCTAssertTrue(VPNProbe.isTunnelUp([
            NetworkInterface(name: "en0", isUp: true, ipv4: "192.168.1.5"),
            NetworkInterface(name: "utun4", isUp: true, ipv4: "10.7.0.1"),
        ]))
    }

    func testSystemTunnelsWithoutIPv4DoNotCount() {
        XCTAssertFalse(VPNProbe.isTunnelUp([
            NetworkInterface(name: "utun0", isUp: true, ipv4: nil),
            NetworkInterface(name: "utun1", isUp: true, ipv4: nil),
        ]))
    }

    func testADownTunnelOrNoTunnelDoesNotCount() {
        XCTAssertFalse(VPNProbe.isTunnelUp([NetworkInterface(name: "utun4", isUp: false, ipv4: "10.7.0.1")]))
        XCTAssertFalse(VPNProbe.isTunnelUp([NetworkInterface(name: "en0", isUp: true, ipv4: "192.168.1.5")]))
        XCTAssertFalse(VPNProbe.isTunnelUp([]))
    }

    func testTheEnableLinkReturnsToOrbit() {
        XCTAssertEqual(VPNProbe.enableURL.absoluteString, "localdevvpn://enable?scheme=orbit")
    }

    @MainActor
    func testTheModelFollowsTheInterfaces() {
        final class Box: @unchecked Sendable { var list: [NetworkInterface] = [] }
        let box = Box()
        let model = ConnectionModel(interfaces: { box.list })
        XCTAssertFalse(model.vpnOn)
        box.list = [NetworkInterface(name: "utun5", isUp: true, ipv4: "10.7.0.1")]
        model.refresh()
        XCTAssertTrue(model.vpnOn)
    }

    func testTheSystemReadDoesNotCrash() {
        _ = VPNProbe.systemInterfaces()
    }
}
