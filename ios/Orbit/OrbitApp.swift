import OrbitKit
import SwiftUI

@main
struct OrbitApp: App {
    @StateObject private var model: SignInModel
    @StateObject private var device: DeviceModel
    @StateObject private var apple: AppleSignInModel
    @StateObject private var pairing = PairingModel(store: KeychainPairingStore())
    @StateObject private var link: DeviceLinkModel
    @StateObject private var installs: InstallModel

    init() {
        let model = OrbitApp.makeModel()
        _model = StateObject(wrappedValue: model)
        _device = StateObject(wrappedValue: DeviceModel(
            client: { model.currentClient() }, registration: ThisDevice.registration,
            sessionEnded: { await model.sessionEnded() }))
        let link = DeviceLinkModel(link: MinimuxerDeviceLink())
        _link = StateObject(wrappedValue: link)
        _installs = StateObject(wrappedValue: InstallModel(
            installer: SideSignInstaller(), store: FileInstalledAppStore(), linkState: { link.state }))
        _apple = StateObject(wrappedValue: AppleSignInModel(
            authenticator: SideSignAuthenticator(orbit: { model.currentClient() }), vault: KeychainAppleVault()))
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model, device: device, apple: apple, pairing: pairing, link: link)
                .environmentObject(installs)
                // Emailed sign-in links come back through the orbit:// scheme.
                .onOpenURL { url in
                    Task { await model.handle(callback: url) }
                }
        }
    }

    @MainActor
    private static func makeModel() -> SignInModel {
        let store = KeychainTokenStore()
        return SignInModel(sessionServer: store.load()?.server) { url in
            APIClient(server: url, store: store)
        }
    }
}
