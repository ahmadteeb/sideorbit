import Combine
import Foundation

/// An app Orbit put on this iPhone.
public struct InstalledApp: Codable, Equatable, Identifiable, Sendable {
    public var id: String { installedBundleID }
    /// The app's own bundle ID, as its source lists it.
    public let bundleID: String
    /// What it was installed as: a free Apple ID needs an ID of its own.
    public let installedBundleID: String
    public let name: String
    public let version: String?
    public let downloadURL: URL
    public let installedAt: Date
    /// When the signature stops working.
    public let expires: Date

    public init(
        bundleID: String, installedBundleID: String, name: String, version: String?,
        downloadURL: URL, installedAt: Date, expires: Date
    ) {
        self.bundleID = bundleID
        self.installedBundleID = installedBundleID
        self.name = name
        self.version = version
        self.downloadURL = downloadURL
        self.installedAt = installedAt
        self.expires = expires
    }
}

public protocol InstalledAppStore: Sendable {
    func load() -> [InstalledApp]
    func save(_ apps: [InstalledApp]) throws
}

/// A JSON file in Application Support, protected until first unlock so a
/// background refresh can read it.
public struct FileInstalledAppStore: InstalledAppStore {
    private let url: URL

    public init(url: URL? = nil) {
        self.url = url ?? ((try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory).appendingPathComponent("installed-apps.json")
    }

    public func load() -> [InstalledApp] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let apps = try? decoder.decode([InstalledApp].self, from: data) { return apps }
        // Keep an unreadable file instead of letting the next save overwrite it.
        try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("unreadable"))
        return []
    }

    public func save(_ apps: [InstalledApp]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try encoder.encode(apps).write(to: url, options: options)
    }
}

/// The steps the install sheet names, in order (design-system/orbit/pages/ios.md).
public enum InstallStep: Int, CaseIterable, Sendable {
    case preparing, signing, uploading, installing

    public var title: String {
        switch self {
        case .preparing: "Preparing"
        case .signing: "Signing"
        case .uploading: "Uploading"
        case .installing: "Installing"
        }
    }
}

/// Why an install stopped, with what to do about it.
public enum InstallFailure: Error, Equatable, LocalizedError {
    case notSignedInToApple
    case appleSessionEnded
    case deviceNotReady(LinkProblem)
    case tooBig
    case downloadFailed
    case notAnApp
    case appIDLimit
    case certificateLimit
    case other(String)

    public var errorDescription: String? {
        switch self {
        case .notSignedInToApple: "Sign in to Apple first (Settings > Apple ID)."
        case .appleSessionEnded: "Your Apple session ended. Sign out of Apple ID in Settings and sign in again."
        case .deviceNotReady(let problem): "\(problem.message) \(problem.fix)"
        case .tooBig: "That app is too big for Orbit to install (the limit is 500 MB)."
        case .downloadFailed: "Orbit couldn't download the app. Check your connection and try again."
        case .notAnApp: "That download isn't an iPhone app Orbit can install. Tell whoever runs the source."
        case .appIDLimit: "Your free Apple ID has used all its App IDs for this week. Apple frees them 7 days after they were made. Try again later or remove an app."
        case .certificateLimit: "Your Apple ID already has the most certificates it can have. Remove one under Settings > Apple ID > Signing certificate."
        case .other(let text): text
        }
    }
}

public protocol AppInstaller: Sendable {
    /// Downloads, signs, uploads and installs. `step` is called as each begins.
    func install(_ app: AltSource.App, step: @escaping @Sendable (InstallStep) -> Void) async throws -> InstalledApp
    func remove(_ app: InstalledApp) async throws
}

@MainActor
public final class InstallModel: ObservableObject {
    public enum State: Equatable {
        case idle
        case working(InstallStep)
        case done(InstalledApp)
        case failed(String)
    }

    @Published public private(set) var state = State.idle
    @Published public private(set) var installed: [InstalledApp]

    private let installer: AppInstaller
    private let store: InstalledAppStore
    private let linkState: @MainActor () -> LinkState
    private var running = false

    /// `startingAt` is for previews.
    public init(
        installer: AppInstaller, store: InstalledAppStore, linkState: @escaping @MainActor () -> LinkState,
        startingAt state: State = .idle
    ) {
        self.installer = installer
        self.store = store
        self.linkState = linkState
        self.state = state
        installed = store.load()
    }

    public var busy: Bool {
        if case .working = state { return true }
        return false
    }

    public func installedApp(bundleID: String) -> InstalledApp? {
        installed.first { $0.bundleID == bundleID }
    }

    /// A free Apple ID keeps at most this many apps signed at once.
    public static let freeSlots = 3

    public var slotsUsed: Int { installed.count }

    /// Removes the app from this iPhone and from the list. If the phone can't be
    /// reached the record stays, so the app isn't forgotten while still installed.
    public func remove(_ app: InstalledApp) async -> String? {
        switch linkState() {
        case .ready: break
        case .problem(let problem): return InstallFailure.deviceNotReady(problem).errorDescription
        case .idle, .connecting: return "Orbit is still connecting to this iPhone. Wait a moment and try again."
        }
        do {
            try await installer.remove(app)
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "Orbit couldn't remove \(app.name). Try again."
        }
        installed.removeAll { $0.installedBundleID == app.installedBundleID }
        try? store.save(installed)
        return nil
    }

    public func reset() {
        if !busy { state = .idle }
    }

    public func install(_ app: AltSource.App) async {
        guard !running else { return }
        running = true
        defer { running = false }
        switch linkState() {
        case .ready: break
        case .problem(let problem):
            state = .failed(InstallFailure.deviceNotReady(problem).errorDescription ?? "")
            return
        case .idle, .connecting:
            state = .failed("Orbit is still connecting to this iPhone. Wait a moment and try again.")
            return
        }
        state = .working(.preparing)
        do {
            let result = try await installer.install(app) { [weak self] step in
                Task { @MainActor in self?.state = .working(step) }
            }
            // A newer install of the same app replaces the older record.
            var list = installed.filter { $0.installedBundleID != result.installedBundleID }
            list.append(result)
            installed = list
            do {
                try store.save(list)
            } catch {
                // The app is on the phone; only the list couldn't be kept.
            }
            state = .done(result)
        } catch {
            state = .failed((error as? LocalizedError)?.errorDescription ?? "The install didn't finish. Try again.")
        }
    }
}

public struct IPAEntry: Sendable, Equatable {
    public let name: String
    public let size: Int64
    public let isSymlink: Bool

    public init(name: String, size: Int64, isSymlink: Bool = false) {
        self.name = name
        self.size = size
        self.isSymlink = isSymlink
    }
}

/// Checks an IPA's file list before anything is extracted. The archive comes from
/// a third-party source, and the unzip code joins each name onto a folder, so a
/// name like `../../x`, or a symlink followed by a file under it, would write
/// outside it. Sizes come from the archive's own headers, so they bound honest
/// archives only.
public enum IPAArchiveCheck {
    public static let maxUncompressedBytes: Int64 = 2 << 30
    public static let maxEntries = 50_000

    public static func validate(_ entries: [IPAEntry]) throws {
        guard !entries.isEmpty, entries.count <= maxEntries else { throw InstallFailure.notAnApp }
        var total: Int64 = 0
        var seen = Set<String>()
        var apps = Set<String>()
        var hasInfoPlist = false
        for entry in entries {
            let name = entry.name
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            guard !name.isEmpty, !name.hasPrefix("/"), !name.contains("\\"), !name.contains("\0"),
                  !parts.contains(".."), !entry.isSymlink, entry.size >= 0,
                  // The device's file system ignores case, so "A" and "a" are one name.
                  seen.insert(name.lowercased()).inserted
            else { throw InstallFailure.notAnApp }
            total += entry.size
            if total > maxUncompressedBytes { throw InstallFailure.tooBig }
            if parts.count >= 3, parts[0] == "Payload", parts[1].lowercased().hasSuffix(".app") {
                apps.insert(String(parts[1]).lowercased())
                if parts.count == 3, parts[2] == "Info.plist" { hasInfoPlist = true }
            }
        }
        guard apps.count == 1, hasInfoPlist else { throw InstallFailure.notAnApp }
    }
}

/// The app's own bundle ID must be what its source said, and never Orbit's.
public enum BundleIDCheck {
    public static func validate(inApp actual: String, listed: String, orbit: String) throws {
        let own = orbit.lowercased()
        let id = actual.lowercased()
        guard actual == listed, !actual.isEmpty,
              id != own, !id.hasPrefix(own + ".")
        else { throw InstallFailure.notAnApp }
    }
}
