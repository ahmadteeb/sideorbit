import OrbitKit
import SwiftUI

/// Owns the model so it lives as long as the screen.
struct CertificatesScreen: View {
    @StateObject private var model = CertificatesModel(service: SideSignCertificates())

    var body: some View { CertificatesView(model: model) }
}

struct CertificatesView: View {
    @ObservedObject var model: CertificatesModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OrbitSpace.xl) {
                Text("Orbit signs your apps with a development certificate on your Apple ID. A free account can only have a few, so Orbit reuses its own.")
                    .foregroundStyle(OrbitColor.textMuted)
                if let message = model.errorMessage {
                    ErrorLabel(message: message)
                    if !model.loaded {
                        Button("Try again") { Task { await model.load() } }
                            .buttonStyle(OrbitSecondaryStyle())
                            .disabled(model.busy)
                    }
                }
                if let activity = model.activity {
                    ProgressView(activity).frame(maxWidth: .infinity)
                }
                if model.loaded {
                    if model.certificates.isEmpty {
                        EmptyStateView(
                            symbol: "checkmark.seal", title: "No certificate yet",
                            message: "Orbit makes one the first time it installs an app. You can make it now."
                        ) {
                            Button("Create Orbit's certificate") { Task { await model.create() } }
                                .buttonStyle(OrbitPrimaryStyle())
                                .disabled(model.busy)
                        }
                    }
                    ForEach(model.certificates) { certificate in
                        row(certificate)
                    }
                    if !model.hasOurs && !model.certificates.isEmpty {
                        Button("Create Orbit's certificate") { Task { await model.create() } }
                            .buttonStyle(OrbitPrimaryStyle())
                            .disabled(model.busy)
                    }
                }
            }
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(OrbitSpace.l)
        }
        .background(OrbitColor.bg.ignoresSafeArea())
        .navigationTitle("Signing certificate")
        .task { await model.load() }
        .onChange(of: model.errorCount) { _ in
            if let message = model.errorMessage { announce(message) }
        }
        .confirmationDialog(
            confirmationTitle, isPresented: Binding(
                get: { model.pendingRevoke != nil }, set: { if !$0 { model.pendingRevoke = nil } }),
            titleVisibility: .visible, presenting: model.pendingRevoke
        ) { target in
            Button("Remove \(describe(target))", role: .destructive) { Task { await model.confirmRevoke() } }
        } message: { target in
            Text(target.isThisIPhones
                 ? "Apps Orbit signed with it stop opening until Orbit signs them again with a new one."
                 : "It may belong to another computer or app signed in to this Apple ID. Apps signed with it there stop opening.")
        }
    }

    private var confirmationTitle: String {
        "Remove \(model.pendingRevoke.map(describe) ?? "this certificate") from your Apple ID?"
    }

    /// Two certificates can share a name, so add what tells them apart.
    private func describe(_ certificate: SigningCertificate) -> String {
        var parts = [certificate.name]
        if let machine = certificate.machineName { parts.append("made by \(machine)") }
        if let expires = certificate.expires { parts.append("expires \(expires.formatted(date: .abbreviated, time: .omitted))") }
        return parts.joined(separator: ", ")
    }

    private func row(_ certificate: SigningCertificate) -> some View {
        VStack(alignment: .leading, spacing: OrbitSpace.s) {
            VStack(alignment: .leading, spacing: OrbitSpace.s) {
            Text(certificate.name).font(.headline).foregroundStyle(OrbitColor.text)
            if certificate.isThisIPhones {
                Label("Used by Orbit on this iPhone", systemImage: "iphone")
                    .foregroundStyle(OrbitColor.primary)
            } else if let machine = certificate.machineName {
                Text("Made by \(machine)").foregroundStyle(OrbitColor.textMuted)
            }
            if let expires = certificate.expires {
                if expires < Date() {
                    Label("Expired", systemImage: "xmark.seal.fill").foregroundStyle(OrbitColor.danger)
                } else if expires.timeIntervalSinceNow < 7 * 86400 {
                    Label("Expires soon", systemImage: "clock.badge.exclamationmark").foregroundStyle(OrbitColor.warning)
                }
                Text("Expires \(expires.formatted(date: .abbreviated, time: .omitted))")
                    .foregroundStyle(OrbitColor.textMuted)
            }
            }
            .accessibilityElement(children: .combine)
            Button("Remove…", role: .destructive) { model.askToRevoke(certificate) }
                .buttonStyle(OrbitSecondaryStyle())
                .foregroundStyle(OrbitColor.danger)
                .disabled(model.busy)
                .accessibilityLabel("Remove \(describe(certificate))")
        }
        .orbitCard()
    }
}

private struct PreviewCertificates: CertificateService {
    func list() async throws -> [SigningCertificate] {
        [
            SigningCertificate(id: "1", name: "iOS Development: Ada Lovelace", machineName: "Orbit", expires: Date().addingTimeInterval(86400 * 300), isThisIPhones: true),
            SigningCertificate(id: "2", name: "iOS Development: Ada Lovelace", machineName: "Ada's MacBook", expires: Date().addingTimeInterval(86400 * 40), isThisIPhones: false),
        ]
    }
    func create() async throws -> SigningCertificate { try await list()[0] }
    func revoke(_ id: String) async throws {}
}

#Preview("Dark") {
    NavigationStack { CertificatesView(model: CertificatesModel(service: PreviewCertificates())) }
        .preferredColorScheme(.dark)
}

#Preview("Light, largest text") {
    NavigationStack { CertificatesView(model: CertificatesModel(service: PreviewCertificates())) }
        .preferredColorScheme(.light)
        .environment(\.dynamicTypeSize, .accessibility5)
}
