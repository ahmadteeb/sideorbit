import OrbitKit
import SwiftUI

struct AppleIDView: View {
    @ObservedObject var model: AppleSignInModel
    @State private var code = ""
    @State private var confirmingSignOut = false
    @FocusState private var focus: Field?

    private enum Field { case appleID, password, code }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OrbitSpace.xl) {
                switch model.phase {
                case .signedOut: signInForm
                case .working(let message): ProgressView(message).frame(maxWidth: .infinity)
                case .asking(let prompt): verification(prompt)
                case .signedIn(let account): signedIn(account)
                }
            }
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(OrbitSpace.l)
        }
        .background(OrbitColor.bg.ignoresSafeArea())
        .navigationTitle("Apple ID")
        .onDisappear { model.abandon() }
        .onChange(of: model.errorCount) { _ in
            if let message = model.errorMessage { announce(message) }
        }
        .onChange(of: model.phase) { phase in
            if case .asking(let prompt) = phase {
                code = ""
                if let error = prompt.error { announce(error) }
            }
        }
    }

    private var signInForm: some View {
        VStack(alignment: .leading, spacing: OrbitSpace.l) {
            Text("Orbit signs apps with your free Apple ID. It stays on this iPhone, in the Keychain, and is never sent to Orbit servers.")
                .foregroundStyle(OrbitColor.textMuted)
            VStack(alignment: .leading, spacing: OrbitSpace.s) {
                Text("Apple ID").font(.headline).foregroundStyle(OrbitColor.text).accessibilityHidden(true)
                TextField("name@example.com", text: $model.appleID)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
                    .modifier(FieldStyle(focused: focus == .appleID))
                    .focused($focus, equals: .appleID)
                    .accessibilityLabel("Apple ID")
            }
            VStack(alignment: .leading, spacing: OrbitSpace.s) {
                Text("Password").font(.headline).foregroundStyle(OrbitColor.text).accessibilityHidden(true)
                SecureField("Password", text: $model.password)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .onSubmit { signIn() }
                    .modifier(FieldStyle(focused: focus == .password))
                    .focused($focus, equals: .password)
                    .accessibilityLabel("Password")
            }
            if let message = model.errorMessage {
                ErrorLabel(message: message)
            }
            Toggle(isOn: $model.remember) {
                VStack(alignment: .leading, spacing: OrbitSpace.xs) {
                    Text("Remember for automatic refresh").foregroundStyle(OrbitColor.text)
                    Text("Lets Orbit refresh your apps in the background. Saved in the Keychain on this iPhone. Turn it off and you'll be asked each time.")
                        .font(.callout).foregroundStyle(OrbitColor.textMuted)
                }
            }
            .tint(OrbitColor.primary)
            Button("Sign in to Apple") { signIn() }
                .buttonStyle(OrbitPrimaryStyle())
        }
    }

    @ViewBuilder
    private func verification(_ prompt: TwoFactorPrompt) -> some View {
        VStack(alignment: .leading, spacing: OrbitSpace.l) {
            Text(title(for: prompt))
                .font(.title2.weight(.semibold))
                .foregroundStyle(OrbitColor.text)
                .accessibilityAddTraits(.isHeader)
            if let error = prompt.error {
                ErrorLabel(message: error)
            }
            VStack(alignment: .leading, spacing: OrbitSpace.s) {
                Text("Verification code").font(.headline).foregroundStyle(OrbitColor.text).accessibilityHidden(true)
                TextField("123456", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .submitLabel(.done)
                    .onSubmit(verify)
                    .modifier(FieldStyle(focused: focus == .code))
                    .focused($focus, equals: .code)
                    .accessibilityLabel("Verification code")
                Button("Verify", action: verify)
                    .buttonStyle(OrbitPrimaryStyle())
                    .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if prompt.mode != .trustedDevice {
                Button("Send the code to my other devices") { model.answer(.trustedDevice) }
                    .buttonStyle(OrbitSecondaryStyle())
            }
            ForEach(prompt.phones) { phone in
                Button("Text a code to \(phone.number)") { model.answer(.text(phoneID: phone.id)) }
                    .buttonStyle(OrbitSecondaryStyle())
                Button("Call \(phone.number)") { model.answer(.call(phoneID: phone.id)) }
                    .buttonStyle(OrbitSecondaryStyle())
            }
            Button("Cancel") { model.answer(.cancel) }
                .buttonStyle(OrbitSecondaryStyle())
        }
        .onAppear { focus = .code }
    }

    private func title(for prompt: TwoFactorPrompt) -> String {
        switch prompt.mode {
        case .chooseMethod: "Verify it's you"
        case .trustedDevice: "Enter the code shown on your other Apple device"
        case .sms: "Enter the code Apple texted you"
        case .voice: "Enter the code Apple read out"
        }
    }

    private func signedIn(_ account: AppleAccountInfo) -> some View {
        VStack(alignment: .leading, spacing: OrbitSpace.l) {
            VStack(alignment: .leading, spacing: OrbitSpace.m) {
                Label("Signed in to Apple", systemImage: "checkmark.circle")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(OrbitColor.text)
                LabeledContent("Apple ID") {
                    Text(account.maskedAppleID).foregroundStyle(OrbitColor.textMuted)
                }
                if !account.name.isEmpty {
                    LabeledContent("Name") { Text(account.name).foregroundStyle(OrbitColor.textMuted) }
                }
                if let team = account.teamID {
                    LabeledContent("Team ID") {
                        Text(team).font(.footnote.monospaced()).foregroundStyle(OrbitColor.textMuted)
                    }
                }
            }
            .orbitCard()
            NavigationLink {
                CertificatesScreen()
            } label: {
                HStack {
                    Label("Signing certificate", systemImage: "checkmark.seal")
                    Spacer()
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
            }
            .buttonStyle(OrbitSecondaryStyle())
            Button("Sign out of Apple ID", role: .destructive) { confirmingSignOut = true }
                .buttonStyle(OrbitSecondaryStyle())
                .foregroundStyle(OrbitColor.danger)
        }
        .confirmationDialog(
            "Sign out of \(account.maskedAppleID)?", isPresented: $confirmingSignOut, titleVisibility: .visible
        ) {
            Button("Sign out of Apple ID", role: .destructive) { model.signOut() }
        } message: {
            Text("Removes the saved password, session and certificate key from this iPhone. Orbit can't refresh your apps until you sign in again. Installed apps stay. The certificate stays on your Apple ID until you remove it under Signing certificate first.")
        }
    }

    private func verify() {
        let entered = code.trimmingCharacters(in: .whitespaces)
        if !entered.isEmpty { model.answer(.code(entered)) }
    }

    private func signIn() {
        focus = nil
        Task { await model.signIn() }
    }
}

private struct FieldStyle: ViewModifier {
    let focused: Bool

    func body(content: Content) -> some View {
        content
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(OrbitSpace.m)
            .frame(minHeight: 44)
            .foregroundStyle(OrbitColor.text)
            .background(OrbitColor.surface2, in: RoundedRectangle(cornerRadius: OrbitRadius.sm))
            .overlay(RoundedRectangle(cornerRadius: OrbitRadius.sm).strokeBorder(OrbitColor.borderStrong))
            .overlay(
                RoundedRectangle(cornerRadius: OrbitRadius.sm + 2)
                    .stroke(OrbitColor.info, lineWidth: focused ? 2 : 0)
                    .padding(-3))
    }
}

#Preview("Sign in, dark") {
    NavigationStack { AppleIDView(model: .preview(.signedOut)) }
        .preferredColorScheme(.dark)
}

#Preview("Verification, light") {
    NavigationStack {
        AppleIDView(model: .preview(.asking(TwoFactorPrompt(
            mode: .sms, phones: [TrustedPhone(id: "1", number: "•• ••• 42")], activePhoneID: "1", error: "That code didn't work."))))
    }
    .preferredColorScheme(.light)
}

#Preview("Sign in, light, largest text") {
    NavigationStack { AppleIDView(model: .preview(.signedOut)) }
        .preferredColorScheme(.light)
        .environment(\.dynamicTypeSize, .accessibility5)
}

#Preview("Verification, dark") {
    NavigationStack {
        AppleIDView(model: .preview(.asking(TwoFactorPrompt(mode: .trustedDevice))))
    }
    .preferredColorScheme(.dark)
}

#Preview("Signed in, largest text") {
    NavigationStack {
        AppleIDView(model: .preview(.signedIn(AppleAccountInfo(appleID: "ada@example.com", name: "Ada Lovelace", teamID: "ABCDE12345"))))
    }
    .environment(\.dynamicTypeSize, .accessibility5)
}
