import OrbitKit
import SwiftUI
import UniformTypeIdentifiers

struct PairingView: View {
    @ObservedObject var model: PairingModel
    @State private var importing = false
    @State private var confirmingRemove = false
    @State private var confirmingReplace = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OrbitSpace.xl) {
                Text("The pairing file lets Orbit talk to this iPhone as a trusted computer, so it can install and refresh apps. It stays in the Keychain on this iPhone and is never sent to Orbit servers. Delete the original from Files once it is imported.")
                    .foregroundStyle(OrbitColor.textMuted)
                if let message = model.errorMessage {
                    ErrorLabel(message: message)
                }
                if let info = model.info {
                    VStack(alignment: .leading, spacing: OrbitSpace.m) {
                        Label("Pairing file saved", systemImage: "checkmark.circle.fill")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(OrbitColor.text)
                        LabeledContent(info.kind == .lockdown ? "Device ID" : "Pairing ID") {
                            Text(info.shortIdentifier).font(.footnote.monospaced()).foregroundStyle(OrbitColor.textMuted)
                        }
                    }
                    .orbitCard()
                    Button("Replace pairing file") { confirmingReplace = true }
                        .buttonStyle(OrbitSecondaryStyle())
                    Button("Remove pairing file", role: .destructive) { confirmingRemove = true }
                        .buttonStyle(OrbitDestructiveStyle())
                } else {
                    EmptyStateView(
                        symbol: "doc.badge.plus", title: "No pairing file",
                        message: "Make one with Orbit Setup (Re-pair only), save it to Files, then import it here."
                    ) {
                        Button("Import pairing file") { importing = true }
                            .buttonStyle(OrbitPrimaryStyle())
                    }
                }
            }
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(OrbitSpace.l)
        }
        .background(OrbitColor.bg.ignoresSafeArea())
        .navigationTitle("Pairing file")
        .onChange(of: model.errorCount) { _ in
            if let message = model.errorMessage { announce(message) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .data]) { result in
            read(result)
        }
        .confirmationDialog(
            "Remove the pairing file \(model.info?.shortIdentifier ?? "")?", isPresented: $confirmingRemove, titleVisibility: .visible
        ) {
            Button("Remove pairing file", role: .destructive) { model.remove() }
        } message: {
            Text("Orbit can't install or refresh apps until you import one again. Installed apps stay.")
        }
        .confirmationDialog(
            "Replace the pairing file \(model.info?.shortIdentifier ?? "")?", isPresented: $confirmingReplace, titleVisibility: .visible
        ) {
            Button("Choose a new file") { importing = true }
        } message: {
            Text("The current file is kept if the new one isn't a valid pairing file.")
        }
    }

    private func read(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else {
            if case .failure = result { model.failedToOpen() }
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        model.importFile(at: url)
    }
}

#Preview("Empty, dark") {
    NavigationStack { PairingView(model: PairingModel(store: PreviewPairingStore())) }
        .preferredColorScheme(.dark)
}

#Preview("Empty, largest text") {
    NavigationStack { PairingView(model: PairingModel(store: PreviewPairingStore())) }
        .environment(\.dynamicTypeSize, .accessibility5)
}

private struct PreviewPairingStore: PairingStore {
    func load() -> Data? { nil }
    func save(_ data: Data) throws {}
    func clear() {}
}
