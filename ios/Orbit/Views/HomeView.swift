import OrbitKit
import SwiftUI
import UserNotifications

struct HomeView: View {
    @ObservedObject var device: DeviceModel
    @ObservedObject var connection: ConnectionModel
    @ObservedObject var pairing: PairingModel
    @ObservedObject var link: DeviceLinkModel
    let server: URL?
    var expiry: Date? = ThisDevice.orbitExpiry()

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var reminders = Reminders.wanted
    @State private var blocked = false
    @State private var vpnAppMissing = false
    @EnvironmentObject private var installs: InstallModel
    @State private var removing: InstalledApp?
    @State private var removeError: (app: String, message: String)?
    @State private var removingNow: String?

    var body: some View {
        ScrollView {
            VStack(spacing: OrbitSpace.xl) {
                orbit
                connectionStrip
                myApps
                listing
                Text("Installing and refreshing other apps isn't built yet.")
                    .font(.callout)
                    .foregroundStyle(OrbitColor.textMuted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(OrbitSpace.l)
        }
        .background(OrbitColor.bg.ignoresSafeArea())
        .navigationTitle("Home")
        .task { await refreshReminders() }
        .onAppear { connection.refresh() }
        .task { await link.connect(pairingFile: pairing.fileData) }
        .onChange(of: pairing.info) { _ in
            Task { await link.connect(pairingFile: pairing.fileData) }
        }
        // Notifications may have been allowed in Settings meanwhile.
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                connection.refresh()
                vpnAppMissing = false
                Task { await link.connect(pairingFile: pairing.fileData) }
                Task { await refreshReminders() }
            }
        }
        .onChange(of: device.state) { state in
            switch state {
            case .listed(let name): announce("\(name) is on your dashboard")
            case .removed: announce("This device was removed on the dashboard")
            case .failed(let message): announce(message)
            case .unknown: break
            }
        }
    }

    private func refreshReminders() async {
        blocked = await Reminders.blocked()
        if reminders, !blocked, let expiry { await Reminders.schedule(expiry: expiry) }
    }

    /// Names only the warnings still to come.
    private func upcoming(_ expiry: Date) -> String {
        let hours = Expiry.reminders(for: expiry, now: Date()).map { $0.id.replacingOccurrences(of: "orbit-expiry-", with: "") }
        let list = hours.count > 1 ? hours.dropLast().joined(separator: ", ") + " and " + hours[hours.count - 1] : hours.first ?? ""
        return "You'll be warned \(list) hours before."
    }

    private var orbit: some View {
        VStack(alignment: .leading, spacing: OrbitSpace.m) {
            if let expiry {
                // Countdowns move on their own, once a minute.
                TimelineView(.everyMinute) { context in
                    StatusLabel(status: status(expiry, now: context.date))
                }
                Text("Orbit itself stops opening after \(expiry.formatted(date: .abbreviated, time: .shortened)).")
                    .foregroundStyle(OrbitColor.textMuted)
                if expiry.timeIntervalSinceNow <= 48 * 3600 {
                    Text("Install it again from your computer before then.")
                        .foregroundStyle(OrbitColor.text)
                }
                reminderControls(expiry)
            } else {
                Label("Orbit's expiry isn't known", systemImage: "questionmark.circle")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(OrbitColor.textMuted)
                Text("This copy has no provisioning profile to read.")
                    .foregroundStyle(OrbitColor.textMuted)
            }
        }
        .orbitCard()
    }

    @ViewBuilder
    private func reminderControls(_ expiry: Date) -> some View {
        if blocked {
            Text("Notifications are off for Orbit. Allow them in Settings to be warned.")
                .foregroundStyle(OrbitColor.text)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(OrbitSecondaryStyle())
        } else if Expiry.reminders(for: expiry, now: Date()).isEmpty {
            Text("It's too close to expiry to schedule a reminder. Install Orbit again now.")
                .foregroundStyle(OrbitColor.text)
        } else if reminders {
            Label(upcoming(expiry), systemImage: "bell")
                .foregroundStyle(OrbitColor.text)
            Button("Turn off reminders") {
                Reminders.disable()
                reminders = false
            }
            .buttonStyle(OrbitSecondaryStyle())
        } else {
            Button("Warn me before it expires") {
                Task {
                    reminders = await Reminders.enable(expiry: expiry)
                    blocked = await Reminders.blocked()
                }
            }
            .buttonStyle(OrbitPrimaryStyle())
        }
    }

    /// What Orbit needs to reach this iPhone: the VPN and a pairing file.
    private var connectionStrip: some View {
        VStack(alignment: .leading, spacing: OrbitSpace.m) {
            if connection.vpnOn {
                Label("VPN is on", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(OrbitColor.primary)
            } else {
                Label("VPN is off", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(OrbitColor.warning)
                Text("Orbit needs LocalDevVPN (a free VPN app) on to reach this iPhone and refresh your apps.")
                    .foregroundStyle(OrbitColor.textMuted)
                Button("Turn on LocalDevVPN") {
                    openURL(VPNProbe.enableURL) { accepted in vpnAppMissing = !accepted }
                }
                .buttonStyle(OrbitSecondaryStyle())
                if vpnAppMissing {
                    ErrorLabel(message: "LocalDevVPN isn't installed. Install it from the App Store, then tap Turn on LocalDevVPN again.")
                }
            }
            if pairing.info != nil {
                Label("Pairing file saved", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(OrbitColor.primary)
            } else {
                Label("No pairing file", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(OrbitColor.warning)
                NavigationLink {
                    PairingView(model: pairing)
                } label: {
                    Text("Import a pairing file").frame(maxWidth: .infinity)
                }
                .buttonStyle(OrbitSecondaryStyle())
            }
            if pairing.info != nil { thisIPhone }
        }
        .orbitCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Connection")
        .onChange(of: link.state) { state in
            switch state {
            case .ready: announce("Connected to this iPhone")
            case .problem(let problem): announce("\(problem.message) \(problem.fix)")
            case .idle, .connecting: break
            }
        }
        .onChange(of: vpnAppMissing) { missing in
            if missing { announce("LocalDevVPN isn't installed. Install it from the App Store.") }
        }
    }

    /// Apps Orbit installed, how long they have, and how many slots are used.
    private var myApps: some View {
        VStack(alignment: .leading, spacing: OrbitSpace.m) {
            Text("My apps").font(.headline).foregroundStyle(OrbitColor.text)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: OrbitSpace.xs) {
                HStack(spacing: OrbitSpace.xs) {
                    ForEach(0..<InstallModel.freeSlots, id: \.self) { index in
                        RoundedRectangle(cornerRadius: OrbitRadius.sm)
                            .fill(index < installs.slotsUsed ? OrbitColor.primary : OrbitColor.surface2)
                            .frame(height: 8)
                    }
                }
                .accessibilityHidden(true)
                Text("\(installs.slotsUsed) of \(InstallModel.freeSlots) app slots used")
                    .font(.callout).foregroundStyle(OrbitColor.textMuted)
                if installs.slotsUsed >= InstallModel.freeSlots {
                    Text("A free Apple ID keeps three apps at a time. Remove one to install another.")
                        .font(.callout).foregroundStyle(OrbitColor.textMuted)
                }
            }
            .accessibilityElement(children: .combine)
            if installs.installed.isEmpty {
                Text("Nothing installed yet. Pick an app in Browse.")
                    .foregroundStyle(OrbitColor.textMuted)
            }
            ForEach(installs.installed) { app in
                VStack(alignment: .leading, spacing: OrbitSpace.s) {
                    VStack(alignment: .leading, spacing: OrbitSpace.xs) {
                        Text(app.name).font(.headline).foregroundStyle(OrbitColor.text)
                        if let version = app.version {
                            Text(version).font(.footnote.monospaced()).foregroundStyle(OrbitColor.textMuted)
                        }
                        TimelineView(.everyMinute) { context in
                            StatusLabel(status: status(app.expires, now: context.date))
                        }
                    }
                    .accessibilityElement(children: .combine)
                    if removingNow == app.installedBundleID {
                        ProgressView("Removing \(app.name)…")
                    } else {
                        Button("Remove \(app.name)…") { removing = app }
                            .buttonStyle(OrbitDestructiveStyle())
                            .disabled(removingNow != nil)
                            .accessibilityLabel("Remove \(app.name)")
                            .accessibilityHint("Asks you to confirm")
                    }
                    if let removeError, removeError.app == app.installedBundleID {
                        ErrorLabel(message: removeError.message)
                    }
                }
                .padding(.top, OrbitSpace.s)
            }
        }
        .orbitCard()
        .confirmationDialog(
            "Remove \(removing?.name ?? "this app") from this iPhone?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { app in
            Button("Remove \(app.name)", role: .destructive) {
                Task {
                    removeError = nil
                    removingNow = app.installedBundleID
                    let problem = await installs.remove(app)
                    removingNow = nil
                    if let problem {
                        removeError = (app.installedBundleID, "Couldn't remove \(app.name). \(problem)")
                        announce("Couldn't remove \(app.name). \(problem)")
                    } else {
                        announce("\(app.name) removed")
                    }
                }
            }
        } message: { app in
            Text("\(app.name) and its data are deleted from this iPhone. You can install it again from Browse.")
        }
    }

    @ViewBuilder
    private var thisIPhone: some View {
        switch link.state {
        case .idle, .connecting:
            ProgressView("Connecting to this iPhone…")
        case .ready:
            Label("Connected to this iPhone", systemImage: "checkmark.circle.fill")
                .foregroundStyle(OrbitColor.primary)
        case .problem(let problem):
            VStack(alignment: .leading, spacing: OrbitSpace.s) {
                Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(OrbitColor.warning)
                Text(problem.fix).foregroundStyle(OrbitColor.textMuted)
            }
            .accessibilityElement(children: .combine)
            if problem.kind != .noPairingFile {
                Button("Try again") { Task { await link.connect(pairingFile: pairing.fileData) } }
                    .buttonStyle(OrbitSecondaryStyle())
            }
            if let detail = problem.detail {
                DisclosureGroup("Details") {
                    Text(detail).font(.footnote.monospaced()).foregroundStyle(OrbitColor.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
                .foregroundStyle(OrbitColor.text)
            }
        }
    }

    private var listing: some View {
        VStack(alignment: .leading, spacing: OrbitSpace.m) {
            switch device.state {
            case .unknown:
                ProgressView("Contacting your dashboard…")
            case .listed(let name):
                Label("\(name) is on your dashboard", systemImage: "checkmark.circle")
                    .foregroundStyle(OrbitColor.text)
                if let server {
                    Link("Open the web dashboard", destination: server)
                        .buttonStyle(OrbitSecondaryStyle())
                }
            case .removed:
                Label("This device was removed on the dashboard", systemImage: "minus.circle")
                    .foregroundStyle(OrbitColor.warning)
                Button("Add it again") { Task { await device.addAgain() } }
                    .buttonStyle(OrbitSecondaryStyle())
            case .failed(let message):
                ErrorLabel(message: message)
                Button("Retry") { Task { await device.checkIn() } }
                    .buttonStyle(OrbitSecondaryStyle())
            }
        }
        .orbitCard()
    }

    private func status(_ expiry: Date, now: Date) -> FreshnessStatus {
        switch Expiry.status(expiry, now: now) {
        case .fresh(let days): .fresh(daysLeft: days)
        case .expiring(let hours): .expiring(hoursLeft: hours)
        case .expired: .expired
        }
    }
}

#Preview("Fresh, dark") {
    NavigationStack {
        HomeView(device: .preview, connection: ConnectionModel(interfaces: { [] }), pairing: .preview, link: .preview, server: nil, expiry: Date().addingTimeInterval(5 * 86400))
    }
    .environmentObject(InstallModel.previewWithApps)
    .preferredColorScheme(.dark)
}

#Preview("Connected, light") {
    NavigationStack {
        HomeView(device: .preview, connection: ConnectionModel(interfaces: { [NetworkInterface(name: "utun4", isUp: true, ipv4: "10.7.0.1")] }), pairing: .preview, link: .preview, server: nil, expiry: Date().addingTimeInterval(5 * 86400))
    }
    .environmentObject(InstallModel.previewWithApps)
    .preferredColorScheme(.light)
}

#Preview("Expiring, VPN off, largest text") {
    NavigationStack {
        HomeView(device: .preview, connection: ConnectionModel(interfaces: { [] }), pairing: .preview, link: .preview, server: nil, expiry: Date().addingTimeInterval(20 * 3600))
    }
    .environmentObject(InstallModel.previewWithApps)
    .environment(\.dynamicTypeSize, .accessibility5)
}

#Preview("Connection problem, largest text") {
    NavigationStack {
        HomeView(
            device: .preview, connection: ConnectionModel(interfaces: { [] }), pairing: .previewWithFile,
            link: .preview(.problem(LinkProblem(.vpnOff, detail: "NoVPN: No utun interface detected")))  , server: nil,
            expiry: Date().addingTimeInterval(5 * 86400))
    }
    .environmentObject(InstallModel.previewWithApps)
    .environment(\.dynamicTypeSize, .accessibility5)
}

#Preview("Connecting, light") {
    NavigationStack {
        HomeView(
            device: .preview, connection: ConnectionModel(interfaces: { [] }), pairing: .previewWithFile,
            link: .preview(.connecting), server: nil, expiry: Date().addingTimeInterval(5 * 86400))
    }
    .environmentObject(InstallModel.previewWithApps)
    .preferredColorScheme(.light)
}

#Preview("Connected, dark") {
    NavigationStack {
        HomeView(
            device: .preview, connection: ConnectionModel(interfaces: { [NetworkInterface(name: "utun4", isUp: true, ipv4: "10.7.0.1")] }),
            pairing: .previewWithFile, link: .preview(.ready), server: nil, expiry: Date().addingTimeInterval(5 * 86400))
    }
    .environmentObject(InstallModel.previewWithApps)
    .preferredColorScheme(.dark)
}

#Preview("No apps, light") {
    NavigationStack {
        HomeView(device: .preview, connection: ConnectionModel(interfaces: { [] }), pairing: .previewWithFile, link: .preview(.ready), server: nil, expiry: Date().addingTimeInterval(5 * 86400))
    }
    .environmentObject(InstallModel.preview(.idle))
    .preferredColorScheme(.light)
}

#Preview("Three apps, largest text") {
    NavigationStack {
        HomeView(device: .preview, connection: ConnectionModel(interfaces: { [NetworkInterface(name: "utun4", isUp: true, ipv4: "10.7.0.1")] }), pairing: .previewWithFile, link: .preview(.ready), server: nil, expiry: Date().addingTimeInterval(5 * 86400))
    }
    .environmentObject(InstallModel.previewWithApps)
    .environment(\.dynamicTypeSize, .accessibility5)
}
