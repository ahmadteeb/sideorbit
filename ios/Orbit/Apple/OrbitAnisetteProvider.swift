import AnisetteKit
import Foundation

/// Anisette v3 through the Orbit gateway. The library's own remote provider
/// can't send the Orbit token, which the gateway requires. Only anisette
/// requests (no Apple ID, password or code) go to this server.
struct OrbitAnisetteProvider: AnisetteDataProvider {
    /// `https://<server>/anisette`
    let base: URL
    let token: @Sendable () async throws -> String

    var requiresLocalLibraries: Bool { false }

    private static let sessions = ProvisioningSessions()
    /// The Orbit token must not follow a redirect to another host.
    private static let urlSession = URLSession(configuration: .ephemeral, delegate: RefuseRedirects(), delegateQueue: nil)

    func getAnisetteHeaders(
        libDir: String, provisioningDir: String, identifier: [UInt8], adiPb: [UInt8]
    ) async throws -> AnisetteDataResponse {
        var call = URLRequest(url: base.appendingPathComponent("v3/get_headers"))
        call.httpMethod = "POST"
        call.timeoutInterval = 30
        call.setValue("application/json", forHTTPHeaderField: "Content-Type")
        call.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        call.httpBody = try JSONSerialization.data(withJSONObject: [
            "identifier": Self.hex(identifier), "adi_pb": Data(adiPb).base64EncodedString(),
        ])
        let (data, response) = try await Self.urlSession.data(for: call)
        guard let http = response as? HTTPURLResponse else { throw Self.unavailable }
        guard http.statusCode == 200 else { throw Self.failure(status: http.statusCode) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: String] else { throw Self.unavailable }
        if json["result"] == "GetHeadersError" {
            throw AnisetteError.invalidResponse(reason: json["message"] ?? "GetHeadersError")
        }
        return try AnisetteDataResponse(from: json)
    }

    func startProvision(
        libDir: String, provisioningDir: String, identifier: [UInt8], spim: [UInt8]
    ) async throws -> (cpim: Data, session: UInt32) {
        var call = URLRequest(url: base.appendingPathComponent("v3/provisioning_session"))
        call.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        var parts = URLComponents(url: call.url!, resolvingAgainstBaseURL: false)!
        parts.scheme = "wss"
        call.url = parts.url
        let socket = Self.urlSession.webSocketTask(with: call)
        socket.resume()
        do {
            while true {
                let message = try await Self.receive(socket)
                switch message["result"] as? String {
                case "GiveIdentifier":
                    try await Self.send(["identifier": Self.hex(identifier)], on: socket)
                case "GiveStartProvisioningData":
                    try await Self.send(["spim": Data(spim).base64EncodedString()], on: socket)
                case "GiveEndProvisioningData":
                    guard let text = message["cpim"] as? String, let cpim = Data(base64Encoded: text) else {
                        throw AnisetteError.invalidResponse(reason: "No cpim in the provisioning answer")
                    }
                    return (cpim, Self.sessions.store(socket))
                default:
                    throw AnisetteError.invalidResponse(reason: message["message"] as? String ?? "Unexpected provisioning step")
                }
            }
        } catch {
            socket.cancel(with: .normalClosure, reason: nil)
            throw error
        }
    }

    func endProvision(
        libDir: String, provisioningDir: String, identifier: [UInt8], session: UInt32, ptm: [UInt8], tk: [UInt8]
    ) async throws -> Data {
        guard let socket = Self.sessions.take(session) else {
            throw AnisetteError.invalidResponse(reason: "The provisioning session was lost")
        }
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        try await Self.send(["ptm": Data(ptm).base64EncodedString(), "tk": Data(tk).base64EncodedString()], on: socket)
        let message = try await Self.receive(socket)
        guard message["result"] as? String == "ProvisioningSuccess",
              let text = message["adi_pb"] as? String, let blob = Data(base64Encoded: text), !blob.isEmpty
        else {
            throw AnisetteError.invalidResponse(reason: message["message"] as? String ?? "Provisioning failed")
        }
        return blob
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static let unavailable = AnisetteError.httpError(statusCode: 502, message: "The anisette server isn't responding. Try again in a few minutes.")

    private static func failure(status: Int) -> Error {
        switch status {
        case 401: return AnisetteError.httpError(statusCode: 401, message: "Your Orbit session ended. Sign in to Orbit again.")
        case 429: return AnisetteError.httpError(statusCode: 429, message: "Too many anisette requests. Wait a while, then try again.")
        default: return unavailable
        }
    }

    private static func send(_ object: [String: String], on socket: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
    }

    private static func receive(_ socket: URLSessionWebSocketTask) async throws -> [String: Any] {
        let text: String
        switch try await socket.receive() {
        case .string(let value): text = value
        case .data(let value): text = String(decoding: value, as: UTF8.self)
        @unknown default: text = ""
        }
        guard let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw AnisetteError.invalidResponse(reason: "Unreadable provisioning message")
        }
        return object
    }
}

/// Sockets kept between the start and the end of one provisioning.
private final class ProvisioningSessions: @unchecked Sendable {
    private let lock = NSLock()
    private var next: UInt32 = 0
    private var open: [UInt32: URLSessionWebSocketTask] = [:]

    func store(_ socket: URLSessionWebSocketTask) -> UInt32 {
        lock.withLock {
            next &+= 1
            open[next] = socket
            return next
        }
    }

    func take(_ id: UInt32) -> URLSessionWebSocketTask? {
        lock.withLock { open.removeValue(forKey: id) }
    }
}

private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
