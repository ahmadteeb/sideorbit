import Combine
import Foundation

/// A pairing file lets this iPhone talk to itself as a trusted computer. It is
/// as sensitive as a password: it stays in the Keychain on this device and is
/// never sent anywhere or logged (AGENTS.md rule 2).
public struct PairingInfo: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case lockdown, remotePairing }

    public let kind: Kind
    /// The device's UDID (lockdown) or pairing identifier.
    public let identifier: String

    public init(kind: Kind, identifier: String) {
        self.kind = kind
        self.identifier = identifier
    }

    /// Enough to recognise the file without showing all of it.
    public var shortIdentifier: String {
        identifier.count > 8 ? String(identifier.prefix(4)) + "…" + String(identifier.suffix(4)) : identifier
    }
}

public enum PairingFileError: Error, Equatable, LocalizedError {
    case unreadable
    case tooLarge
    case missingKeys

    public var errorDescription: String? {
        switch self {
        case .unreadable: "That file isn't a pairing file. Pick the one Orbit Setup made, or one from iloader."
        case .tooLarge: "That file is too big to be a pairing file."
        case .missingKeys: "That pairing file is incomplete. Make a new one with Orbit Setup (Re-pair only)."
        }
    }
}

public enum PairingFileCheck {
    static let maxBytes = 256 * 1024
    private static let lockdownKeys = [
        "WiFiMACAddress", "SystemBUID", "RootPrivateKey", "HostPrivateKey", "HostID",
        "RootCertificate", "UDID", "EscrowBag", "HostCertificate", "DeviceCertificate",
    ]
    private static let remoteKeys = ["private_key", "public_key", "identifier"]

    private static let textKeys: Set<String> = ["WiFiMACAddress", "SystemBUID", "HostID", "UDID", "identifier"]

    private static func hasRightType(_ value: Any?, key: String) -> Bool {
        textKeys.contains(key) ? value is String : value is Data
    }

    /// Reads a picked file without loading more than the cap into memory.
    public static func read(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        guard data.count <= maxBytes else { throw PairingFileError.tooLarge }
        return data
    }

    /// Accepts either format SideStore uses (`ALTPairingFile.mobiledevicepairing`,
    /// `PairingFile_Lockdown.plist`, `PairingFile_RemoteRP.plist`).
    public static func validate(_ data: Data) throws -> PairingInfo {
        guard data.count <= maxBytes else { throw PairingFileError.tooLarge }
        guard let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        else { throw PairingFileError.unreadable }
        if plist["UDID"] != nil || plist["HostID"] != nil {
            // Right keys with junk values would replace a working file and fail later.
            guard lockdownKeys.allSatisfy({ hasRightType(plist[$0], key: $0) }),
                  let udid = plist["UDID"] as? String, !udid.isEmpty
            else { throw PairingFileError.missingKeys }
            return PairingInfo(kind: .lockdown, identifier: udid)
        }
        if plist["private_key"] != nil || plist["identifier"] != nil {
            guard remoteKeys.allSatisfy({ hasRightType(plist[$0], key: $0) }),
                  let id = plist["identifier"] as? String, !id.isEmpty
            else { throw PairingFileError.missingKeys }
            return PairingInfo(kind: .remotePairing, identifier: id)
        }
        throw PairingFileError.unreadable
    }
}

public protocol PairingStore: Sendable {
    func load() -> Data?
    func save(_ data: Data) throws
    func clear()
}

/// After first unlock, so a background refresh can read it with the screen locked
/// (resolves P11).
public struct KeychainPairingStore: PairingStore {
    private let item: KeychainItem

    public init(service: String = "dev.orbitstore.Orbit.pairing") {
        item = KeychainItem(service: service, account: "pairing-file")
    }

    public func load() -> Data? { item.load() }
    public func save(_ data: Data) throws { try item.save(data) }
    public func clear() { item.clear() }
}

@MainActor
public final class PairingModel: ObservableObject {
    @Published public private(set) var info: PairingInfo?
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var errorCount = 0

    private let store: PairingStore

    public init(store: PairingStore) {
        self.store = store
        info = store.load().flatMap { try? PairingFileCheck.validate($0) }
    }

    /// The stored file, for the connection to read. Never log or show it.
    public var fileData: Data? { info == nil ? nil : store.load() }

    /// Replaces any earlier file only if the new one is valid.
    public func importFile(_ data: Data) {
        errorMessage = nil
        do {
            let found = try PairingFileCheck.validate(data)
            try store.save(data)
            info = found
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "Orbit couldn't save that file. Try again."
            errorCount += 1
        }
    }

    /// Reads and imports a picked file.
    public func importFile(at url: URL) {
        do {
            importFile(try PairingFileCheck.read(url))
        } catch let error as PairingFileError {
            errorMessage = error.errorDescription
            errorCount += 1
        } catch {
            failedToOpen()
        }
    }

    public func failedToOpen() {
        errorMessage = "Orbit couldn't open that file. Try again."
        errorCount += 1
    }

    public func remove() {
        store.clear()
        info = nil
        errorMessage = nil
    }
}
