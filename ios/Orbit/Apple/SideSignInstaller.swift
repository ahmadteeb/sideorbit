import Foundation
import Minimuxer
import OrbitKit
import SideSign
import UIKit

/// Downloads an app, gives it IDs of its own, signs it with Orbit's certificate
/// and installs it through the connection to this iPhone. Credentials stay on
/// the device (AGENTS.md rule 1). Never call `SideSignLogging.setLogging(true)`.
struct SideSignInstaller: AppInstaller {
    private let certificates = SideSignCertificates()
    private static let maxExtensions = 5
    private static let maxSignedBytes: Int64 = 600 << 20

    func install(_ app: AltSource.App, step: @escaping @Sendable (InstallStep) -> Void) async throws -> InstalledApp {
        step(.preparing)
        let core = Minimuxer.shared.core
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("orbit-install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        do {
            let (portal, auth, team) = try await AppleContext.load()
            let keys = try await certificates.ensureKey()
            try await register(core: core, portal: portal, auth: auth, team: team)

            let ipa = try await IPADownload.fetch(app.downloadURL, into: work)
            try Self.checkArchive(ipa)
            let appURL = try FileManager.default.unzipAppBundle(at: ipa, to: work.appendingPathComponent("unpacked"))
            guard let unpacked = AppBundle(fileURL: appURL) else { throw InstallFailure.notAnApp }
            // Before any App ID is made: it must be the app the source listed, and never Orbit.
            try BundleIDCheck.validate(inApp: unpacked.bundleIdentifier, listed: app.bundleID, orbit: Bundle.main.bundleIdentifier ?? "dev.orbitstore.Orbit")
            guard unpacked.appExtensions.count <= Self.maxExtensions else {
                throw InstallFailure.other("That app has too many extensions for a free Apple ID (more than \(Self.maxExtensions)). Nothing was installed.")
            }
            let installedID = try Self.rename(appURL, team: team.identifier)

            guard let bundle = AppBundle(fileURL: appURL) else { throw InstallFailure.notAnApp }
            var profiles: [ProvisioningProfile] = []
            let existing = try await portal.fetchAppIDs(for: team, session: auth.session)
            for target in [bundle] + Array(bundle.appExtensions) {
                let appID: AppID
                if let found = existing.first(where: { $0.bundleIdentifier == target.bundleIdentifier }) {
                    appID = found
                } else {
                    appID = try await portal.addAppID(
                        withName: Self.appIDName(target.name), bundleIdentifier: target.bundleIdentifier, team: team, session: auth.session)
                }
                profiles.append(try await portal.downloadProvisioningProfile(for: appID, team: team, session: auth.session))
            }

            step(.signing)
            try await AppBundleSigner(team: team, keyStore: keys).signApp(at: appURL, provisioningProfiles: profiles)
            let signed = try FileManager.default.zipAppBundle(at: appURL)
            // The whole file goes to the device in memory, so bound it.
            let size = (try? FileManager.default.attributesOfItem(atPath: signed.path)[.size] as? NSNumber)?.int64Value ?? 0
            guard size <= Self.maxSignedBytes else { throw InstallFailure.tooBig }
            let bytes = try Data(contentsOf: signed, options: .mappedIfSafe)

            step(.uploading)
            try await core.sendIpaAfc(bundleId: installedID, ipaBytes: bytes)
            step(.installing)
            try await core.installIpa(bundleId: installedID)

            return InstalledApp(
                bundleID: app.bundleID, installedBundleID: installedID, name: app.name, version: app.version,
                downloadURL: app.downloadURL, installedAt: Date(),
                expires: profiles.map(\.expirationDate).min() ?? Date().addingTimeInterval(7 * 86400))
        } catch let failure as InstallFailure {
            throw failure
        } catch SigningCertificateError.notSignedIn {
            throw InstallFailure.notSignedInToApple
        } catch SigningCertificateError.sessionExpired {
            throw InstallFailure.appleSessionEnded
        } catch SigningCertificateError.limitReached {
            throw InstallFailure.certificateLimit
        } catch DeveloperPortalError.maximumAppIDLimitReached {
            throw InstallFailure.appIDLimit
        } catch DeveloperPortalError.tooManyCertificates {
            throw InstallFailure.certificateLimit
        } catch let error as LocalizedError {
            throw InstallFailure.other(error.errorDescription ?? "The install didn't finish. Try again.")
        } catch {
            throw InstallFailure.other("The install didn't finish. Try again.")
        }
    }

    func remove(_ app: InstalledApp) async throws {
        do {
            try await Minimuxer.shared.core.removeApp(bundleId: app.installedBundleID)
        } catch let error as MinimuxerError {
            throw InstallFailure.other("Orbit couldn't remove \(app.name). \(LinkProblem(.other, detail: error.description).fix)")
        }
    }

    /// Registers this iPhone with the Apple ID's team once, so profiles include it.
    private func register(
        core: any MinimuxerAPI, portal: DeveloperPortal, auth: AuthSession, team: Team
    ) async throws {
        let udid = try await core.fetchUDID()
        let known = try await portal.fetchDevices(for: team, types: .iPhone, session: auth.session)
        guard !known.contains(where: { $0.identifier.caseInsensitiveCompare(udid) == .orderedSame }) else { return }
        let name = await MainActor.run { UIDevice.current.name }
        _ = try await portal.registerDevice(name: name, identifier: udid, type: .iPhone, team: team, session: auth.session)
    }

    private static func checkArchive(_ ipa: URL) throws {
        let reader = try Archive.Reader.open(at: ipa)
        let entries = try reader.entries()
        try IPAArchiveCheck.validate(entries.map {
            // The top 16 bits of the attributes are the Unix mode; 0o120000 is a symlink.
            IPAEntry(name: $0.filename, size: $0.uncompressedSize, isSymlink: (($0.externalAttributes >> 16) & 0o170000) == 0o120000)
        })
    }

    /// A free Apple ID can't reuse the app's own IDs, so each gets the team ID
    /// appended. Returns the app's new bundle ID.
    private static func rename(_ appURL: URL, team: String) throws -> String {
        guard let main = AppBundle(fileURL: appURL) else { throw InstallFailure.notAnApp }
        let oldMain = main.bundleIdentifier
        func renamed(_ id: String) -> String { id + "." + team }
        for target in [main] + Array(main.appExtensions) {
            var plist = target.infoPlist
            plist["CFBundleIdentifier"] = renamed(target.bundleIdentifier)
            if plist["WKCompanionAppBundleIdentifier"] as? String == oldMain {
                plist["WKCompanionAppBundleIdentifier"] = renamed(oldMain)
            }
            try target.writeInfoPlist(plist)
        }
        return renamed(oldMain)
    }

    /// Apple only accepts letters, digits and spaces in an App ID's name.
    private static func appIDName(_ name: String) -> String {
        let clean = String(name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " })
            .trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "Orbit app" : clean
    }
}
