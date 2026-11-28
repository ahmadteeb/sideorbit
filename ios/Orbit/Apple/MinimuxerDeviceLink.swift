import Foundation
import Minimuxer
import MinimuxerCommon
import OrbitKit

/// Orbit's connection to this iPhone through minimuxer, over LocalDevVPN. The
/// pairing file never leaves the device (AGENTS.md rule 2).
///
/// Never call `setLogging(true)`: minimuxer logs with `print` (D43).
final class MinimuxerDeviceLink: DeviceLink, @unchecked Sendable {
    private let muxer = Minimuxer.shared
    private let lock = NSLock()
    private var emproxyStarted = false

    func start(pairingFile: Data) async throws -> LinkProblem? {
        // The default backend doesn't run the usbmuxd proxy that serves the pairing record.
        muxer.set(MinimuxerParams(backend: .idevice))
        muxer.core.setLogging(false)
        try await startEmproxyOnce()
        // An empty override lets minimuxer find the VPN peer on its own.
        await muxer.core.bindConnectionConfig(ConnectionConfigBinding(
            setTunnelIfaceIp: { _ in }, setTunnelPeerIp: { _ in }, setTunnelPeerSubnetMask: { _ in },
            setTunnelPeerReachable: { _ in }, setTunnelIfaceSubnetMask: { _ in },
            getRemoteServerIp: { "" }, setRemoteReachable: { _ in },
            getOverrideTunnelPeerIp: { "" }, setOverrideTunnelPeerReachable: { _ in },
            getConnectionMode: { .localVPN }))
        let folder = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("minimuxer", isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        do {
            try await muxer.core.start(pairingFile: String(decoding: pairingFile, as: UTF8.self), mountPath: folder.path)
        } catch let error as MinimuxerError {
            return Self.problem(for: error)
        }
        return nil
    }

    func readiness() async -> LinkProblem? {
        switch await muxer.core.isReady() {
        case .success: nil
        case .failure(let error): Self.problem(for: error)
        }
    }

    func stop() async {
        try? await muxer.core.stop()
    }

    private func startEmproxyOnce() async throws {
        if lock.withLock({ emproxyStarted }) { return }
        try await muxer.emproxy.start()
        lock.withLock { emproxyStarted = true }
    }

    private static func problem(for error: MinimuxerError) -> LinkProblem {
        let detail = error.description
        switch error {
        case .noVPN, .invalidVPN: return LinkProblem(.vpnOff, detail: detail)
        case .pairingNotLoaded, .invalidPairing: return LinkProblem(.pairingRejected, detail: detail)
        case .noDevice, .notReachable, .noConnection, .muxerNotListening: return LinkProblem(.unreachable, detail: detail)
        default: return LinkProblem(.other, detail: detail)
        }
    }
}
