import Combine
import Foundation

/// Why Orbit can't reach this iPhone, in words the user can act on.
public struct LinkProblem: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case noPairingFile, vpnOff, pairingRejected, unreachable, other
    }

    public let kind: Kind
    /// Technical detail for a "Details" disclosure. Never a credential.
    public let detail: String?

    public init(_ kind: Kind, detail: String? = nil) {
        self.kind = kind
        self.detail = detail.map(Self.redact)
    }

    /// Details get pasted into bug reports: drop device IDs and addresses.
    static func redact(_ text: String) -> String {
        var result = text
        let patterns = [
            #"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}"#,
            #"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#,
            #"\b\d{1,3}(\.\d{1,3}){3}\b"#,
            #"[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}"#,
        ]
        for pattern in patterns {
            result = result.replacingOccurrences(of: pattern, with: "…", options: .regularExpression)
        }
        return result.count > 300 ? String(result.prefix(300)) + "…" : result
    }

    public var message: String {
        switch kind {
        case .noPairingFile: "Orbit has no pairing file yet."
        case .vpnOff: "LocalDevVPN is off."
        case .pairingRejected: "This iPhone doesn't accept the pairing file."
        case .unreachable: "Orbit couldn't reach this iPhone."
        case .other: "Something stopped Orbit from reaching this iPhone."
        }
    }

    public var fix: String {
        switch kind {
        case .noPairingFile: "Import a pairing file from Orbit Setup, then try again."
        case .vpnOff: "Turn on LocalDevVPN, then tap Try again."
        case .pairingRejected: "Make a new pairing file with Orbit Setup (Re-pair only) and import it."
        case .unreachable: "Check that LocalDevVPN is on and Wi-Fi or cellular is connected, then tap Try again."
        case .other: "Tap Try again. If it keeps happening, open Details and share them when you ask for help."
        }
    }
}

public enum LinkState: Equatable, Sendable {
    case idle, connecting, ready
    case problem(LinkProblem)
}

/// The connection from Orbit to this iPhone's own services (installd, AFC).
public protocol DeviceLink: Sendable {
    /// Loads the pairing file and starts the connection.
    func start(pairingFile: Data) async throws -> LinkProblem?
    /// nil when ready.
    func readiness() async -> LinkProblem?
    func stop() async
}

@MainActor
public final class DeviceLinkModel: ObservableObject {
    @Published public private(set) var state = LinkState.idle

    private let link: DeviceLink
    private var startedWith: Data?
    private var working = false

    public init(link: DeviceLink, startingAt state: LinkState = .idle) {
        self.link = link
        self.state = state
    }

    /// Starts, restarts when the pairing file changed, or just rechecks.
    public func connect(pairingFile: Data?) async {
        guard !working else { return }
        working = true
        defer { working = false }
        guard let pairingFile else {
            if startedWith != nil { await link.stop() }
            startedWith = nil
            state = .problem(LinkProblem(.noPairingFile))
            return
        }
        state = .connecting
        if startedWith != pairingFile {
            if startedWith != nil { await link.stop() }
            startedWith = nil
            do {
                if let problem = try await link.start(pairingFile: pairingFile) {
                    state = .problem(problem)
                    return
                }
                startedWith = pairingFile
            } catch {
                state = .problem(LinkProblem(.other, detail: String(describing: error)))  // redacted by LinkProblem
                return
            }
        }
        if let problem = await link.readiness() {
            state = .problem(problem)
        } else {
            state = .ready
        }
    }
}
