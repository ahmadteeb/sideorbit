import OrbitKit
import SwiftUI

struct RootView: View {
    @ObservedObject var model: SignInModel
    @ObservedObject var device: DeviceModel
    @ObservedObject var apple: AppleSignInModel
    @ObservedObject var pairing: PairingModel
    @ObservedObject var link: DeviceLinkModel

    var body: some View {
        if model.signedIn {
            MainTabView(model: model, device: device, apple: apple, pairing: pairing, link: link)
        } else {
            // Also covers a sign-out that happened while the app was closed.
            SignInView(model: model)
                .onAppear { device.forget() }
        }
    }
}
