import XCTest
@testable import OrbitKit

private final class FakeLink: DeviceLink, @unchecked Sendable {
    var startProblem: LinkProblem?
    var startError: Error?
    var ready: LinkProblem?
    var starts: [Data] = []
    var stops = 0

    func start(pairingFile: Data) async throws -> LinkProblem? {
        starts.append(pairingFile)
        if let startError { throw startError }
        return startProblem
    }
    func readiness() async -> LinkProblem? { ready }
    func stop() async { stops += 1 }
}

private struct Boom: Error {}

@MainActor
final class DeviceLinkModelTests: XCTestCase {
    func testNoPairingFileIsAProblemWithAFix() async {
        let model = DeviceLinkModel(link: FakeLink())
        await model.connect(pairingFile: nil)
        XCTAssertEqual(model.state, .problem(LinkProblem(.noPairingFile)))
        XCTAssertFalse(LinkProblem(.noPairingFile).fix.isEmpty)
    }

    func testStartsOnceAndThenOnlyRechecks() async {
        let link = FakeLink()
        let model = DeviceLinkModel(link: link)
        await model.connect(pairingFile: Data([1]))
        await model.connect(pairingFile: Data([1]))
        XCTAssertEqual(model.state, .ready)
        XCTAssertEqual(link.starts.count, 1)
    }

    func testANewPairingFileRestarts() async {
        let link = FakeLink()
        let model = DeviceLinkModel(link: link)
        await model.connect(pairingFile: Data([1]))
        await model.connect(pairingFile: Data([2]))
        XCTAssertEqual(link.starts, [Data([1]), Data([2])])
        XCTAssertEqual(link.stops, 1)
    }

    func testRemovingTheFileStopsTheLink() async {
        let link = FakeLink()
        let model = DeviceLinkModel(link: link)
        await model.connect(pairingFile: Data([1]))
        await model.connect(pairingFile: nil)
        XCTAssertEqual(link.stops, 1)
        XCTAssertEqual(model.state, .problem(LinkProblem(.noPairingFile)))
    }

    func testProblemsFromStartAndReadinessAreShown() async {
        let link = FakeLink()
        link.startProblem = LinkProblem(.pairingRejected)
        let model = DeviceLinkModel(link: link)
        await model.connect(pairingFile: Data([1]))
        XCTAssertEqual(model.state, .problem(LinkProblem(.pairingRejected)))

        let second = FakeLink()
        second.ready = LinkProblem(.vpnOff)
        let other = DeviceLinkModel(link: second)
        await other.connect(pairingFile: Data([1]))
        XCTAssertEqual(other.state, .problem(LinkProblem(.vpnOff)))
        second.ready = nil
        await other.connect(pairingFile: Data([1]))
        XCTAssertEqual(other.state, .ready, "Try again works once the VPN is on")
    }

    func testAFailedStartIsRetriedNextTime() async {
        let link = FakeLink()
        link.startError = Boom()
        let model = DeviceLinkModel(link: link)
        await model.connect(pairingFile: Data([1]))
        guard case .problem(let problem) = model.state else { return XCTFail() }
        XCTAssertEqual(problem.kind, .other)
        link.startError = nil
        await model.connect(pairingFile: Data([1]))
        XCTAssertEqual(link.starts.count, 2)
        XCTAssertEqual(model.state, .ready)
    }
}
