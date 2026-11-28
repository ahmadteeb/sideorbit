import OrbitKit
import SwiftUI
import UIKit

/// Named steps while an app installs (design-system/orbit/pages/ios.md).
struct InstallSheet: View {
    @ObservedObject var installs: InstallModel
    let app: AltSource.App
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OrbitSpace.xl) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(OrbitColor.text)
                        .accessibilityAddTraits(.isHeader)
                    switch installs.state {
                    case .idle, .working: steps
                    case .done(let installed): done(installed)
                    case .failed(let message): failed(message)
                    }
                }
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
                .padding(OrbitSpace.l)
            }
            .background(OrbitColor.bg.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(installs.busy)
        }
        .task { if installs.state == .idle { await installs.install(app) } }
        // The screen must stay on while an install runs.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            installs.reset()
        }
        .onChange(of: installs.state) { state in
            switch state {
            case .working(let step) where step != .preparing: announce("\(step.title)")
            case .done: UINotificationFeedbackGenerator().notificationOccurred(.success); announce("\(app.name) is installed")
            case .failed(let message): UINotificationFeedbackGenerator().notificationOccurred(.error); announce(message)
            case .idle, .working: break
            }
        }
    }

    private var title: String {
        switch installs.state {
        case .done: "\(app.name) is installed"
        case .failed: "Couldn't install \(app.name)"
        case .idle, .working: "Installing \(app.name)"
        }
    }

    private var current: InstallStep? {
        if case .working(let step) = installs.state { return step }
        return nil
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: OrbitSpace.m) {
            ForEach(InstallStep.allCases, id: \.self) { step in
                HStack(spacing: OrbitSpace.m) {
                    if let current, step.rawValue < current.rawValue {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(OrbitColor.primary).accessibilityHidden(true)
                    } else if step == current {
                        ProgressView().accessibilityHidden(true)
                    } else {
                        Image(systemName: "circle").foregroundStyle(OrbitColor.textMuted).accessibilityHidden(true)
                    }
                    Text(step.title).foregroundStyle(step == current ? OrbitColor.text : OrbitColor.textMuted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(status(of: step))
            }
            Text("Keep Orbit open. This can take a minute or two.")
                .font(.callout)
                .foregroundStyle(OrbitColor.textMuted)
        }
        .orbitCard()
    }

    private func status(of step: InstallStep) -> String {
        guard let current else { return "Waiting" }
        if step.rawValue < current.rawValue { return "Done" }
        return step == current ? "In progress" : "Waiting"
    }

    private func done(_ installed: InstalledApp) -> some View {
        VStack(alignment: .leading, spacing: OrbitSpace.l) {
            Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(OrbitColor.primary)
            Text("Open it from your Home Screen. If it says the developer isn't trusted, trust it in Settings > General > VPN & Device Management. Orbit will refresh it before \(installed.expires.formatted(date: .abbreviated, time: .omitted)).")
                .foregroundStyle(OrbitColor.textMuted)
            Button("Close") { dismiss() }.buttonStyle(OrbitPrimaryStyle())
        }
    }

    private func failed(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: OrbitSpace.l) {
            ErrorLabel(message: message)
            Button("Try again") { Task { await installs.install(app) } }.buttonStyle(OrbitPrimaryStyle())
            Button("Close") { dismiss() }.buttonStyle(OrbitSecondaryStyle())
        }
    }
}

private struct PreviewInstaller: AppInstaller {
    func install(_ app: AltSource.App, step: @escaping @Sendable (InstallStep) -> Void) async throws -> InstalledApp {
        throw InstallFailure.downloadFailed
    }
    func remove(_ app: InstalledApp) async throws {}
}

private struct PreviewApps: InstalledAppStore {
    var apps: [InstalledApp] = []
    func load() -> [InstalledApp] { apps }
    func save(_ apps: [InstalledApp]) throws {}
}

extension InstallModel {
    static func preview(_ state: State, apps: [InstalledApp] = []) -> InstallModel {
        InstallModel(installer: PreviewInstaller(), store: PreviewApps(apps: apps), linkState: { .ready }, startingAt: state)
    }

    /// Three apps in different states, for the Home previews.
    static var previewWithApps: InstallModel {
        func app(_ name: String, daysLeft: Double) -> InstalledApp {
            InstalledApp(
                bundleID: name, installedBundleID: name + ".TEAM", name: name, version: "1.2.3",
                downloadURL: URL(string: "https://example.com/\(name).ipa")!, installedAt: Date(),
                expires: Date().addingTimeInterval(daysLeft * 86400))
        }
        return .preview(.idle, apps: [app("Fresh", daysLeft: 5), app("Soon", daysLeft: 1), app("Gone", daysLeft: -1)])
    }
}

private let previewApp = AltSource.App(
    bundleID: "com.example.app", name: "Example", developer: "Ada", summary: nil, version: "1.0", size: nil,
    minOSVersion: nil, downloadURL: URL(string: "https://example.com/app.ipa")!, entitlements: [], privacyKeys: [])

#Preview("Signing, largest text") {
    InstallSheet(installs: .preview(.working(.uploading)), app: previewApp)
        .environment(\.dynamicTypeSize, .accessibility5)
}

#Preview("Failed, dark") {
    InstallSheet(installs: .preview(.failed(InstallFailure.certificateLimit.errorDescription ?? "")), app: previewApp)
        .preferredColorScheme(.dark)
}

#Preview("Signing, dark") {
    InstallSheet(installs: .preview(.working(.signing)), app: previewApp).preferredColorScheme(.dark)
}

#Preview("Failed, largest text") {
    InstallSheet(installs: .preview(.failed(InstallFailure.appIDLimit.errorDescription ?? "")), app: previewApp)
        .environment(\.dynamicTypeSize, .accessibility5)
}

#Preview("Done, light") {
    InstallSheet(
        installs: .preview(.done(InstalledApp(
            bundleID: "com.example.app", installedBundleID: "com.example.app.TEAM", name: "Example", version: "1.0",
            downloadURL: URL(string: "https://example.com/app.ipa")!, installedAt: Date(), expires: Date().addingTimeInterval(7 * 86400)))),
        app: previewApp
    ).preferredColorScheme(.light)
}
