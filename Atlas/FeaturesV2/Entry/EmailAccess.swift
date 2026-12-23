import SwiftUI

struct EmailAccess: View {
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focus: AccessState.Field?
    @AccessibilityFocusState private var noticeFocused: Bool
    @State private var form = AccessState()

    private typealias Space = AtlasDesign.Space
    private typealias Ink = AtlasDesign.Ink
    private var creating: Bool { form.mode == .create }
    private var busy: Bool { form.inFlight != nil || auth.isLoading }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.group) {
                    VStack(alignment: .leading, spacing: Space.tight) {
                        Text(creating ? "Create an account" : "Sign in")
                            .font(AtlasDesign.TypeStyle.masthead)
                            .accessibilityAddTraits(.isHeader)
                        Text(creating
                             ? "Use an email address you can check."
                             : "Enter the email you use for Atlas.")
                    }

                    VStack(alignment: .leading, spacing: Space.inset) {
                        AccessField(title: "Email", icon: "envelope") {
                            TextField("Email", text: $form.email, prompt: Text("you@example.com").foregroundStyle(Ink.prompt(contrast)))
                                .textContentType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.emailAddress)
                                .focused($focus, equals: .email)
                                .submitLabel(.next)
                                .onSubmit { focus = form.nextField(after: .email, recovering: false) }
                        }
                        AccessField(title: "Password", icon: "lock") {
                            SecureField("Password", text: $form.password, prompt: Text("6 or more characters").foregroundStyle(Ink.prompt(contrast)))
                                .textContentType(creating ? .newPassword : .password)
                                .focused($focus, equals: .password)
                                .submitLabel(.go)
                                .onSubmit { perform(form.submission) }
                        }
                        if !form.password.isEmpty && form.password.count < 6 {
                            Text("Use at least 6 characters.")
                                .font(AtlasDesign.TypeStyle.support)
                        }
                    }
                    .disabled(busy)
                    .onChange(of: form.email) { _, _ in if !busy { clearMessages() } }
                    .onChange(of: form.password) { _, _ in
                        if !busy { auth.errorMessage = nil }
                    }

                    if let message = auth.errorMessage ?? auth.passwordResetMessage {
                        AccessNotice(message: message, failed: auth.errorMessage != nil)
                            .accessibilityIdentifier("entry.notice")
                            .id("notice")
                            .accessibilityFocused($noticeFocused)
                    }
                    VStack(spacing: Space.tight) {
                        Button { perform(form.submission) } label: {
                            if let operation = form.inFlight {
                                HStack(spacing: Space.tight) {
                                    ProgressView().tint(Ink.background).accessibilityHidden(true)
                                    Text(operation == .reset ? "Sending email…" :
                                            creating ? "Creating account…" : "Signing in…")
                                }
                            } else {
                                Text(creating ? "Create Account" : "Sign In")
                            }
                        }
                        .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: form.inFlight != nil))
                        .disabled(!form.canSubmit || busy)

                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: Space.related) {
                                switchAccount.fixedSize()
                                Spacer(minLength: Space.tight)
                                reset.fixedSize()
                            }
                            VStack(spacing: Space.tight) { switchAccount; reset }
                                .frame(maxWidth: .infinity)
                        }
                        .font(AtlasDesign.TypeStyle.support.weight(.semibold))
                        .disabled(busy)
                    }
                }
                .frame(maxWidth: AtlasDesign.Layout.formWidth, alignment: .leading)
                .padding(.horizontal, AtlasDesign.Layout.gutter(for: sizeClass))
                .padding(.vertical, Space.group)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: auth.errorMessage ?? auth.passwordResetMessage) { _, message in
                if message != nil {
                    reader.scrollTo("notice", anchor: .center)
                    noticeFocused = true
                }
            }
        }
        .background(Ink.background)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy)
        .onDisappear { if !busy { clearMessages() } }
    }

    private var switchAccount: some View {
        Button {
            focus = nil
            form.toggleMode()
            clearMessages()
        } label: {
            Text(creating ? "Have an account? Sign In" : "Create Account")
                .underline()
                .frame(minHeight: AtlasDesign.Layout.hit)
        }
        .tint(Ink.link)
    }

    private var reset: some View {
        Button { perform(.reset) } label: {
            Text("Send reset link")
                .underline(form.canReset)
                .frame(minHeight: AtlasDesign.Layout.hit)
        }
        .tint(Ink.link)
        .disabled(!form.canReset)
        .accessibilityHint(form.canReset
                           ? "Sends a password reset link to the email you entered."
                           : "Enter your email first.")
    }

    private func clearMessages() {
        auth.errorMessage = nil
        auth.passwordResetMessage = nil
    }

    private func perform(_ operation: AccessState.Operation) {
        guard !busy, form.begin(operation) else { return }
        focus = nil
        clearMessages()
        Task { @MainActor in
            defer { form.finish() }
            switch operation {
            case .signIn: await auth.signInWithEmail(email: form.address, password: form.password)
            case .create:
                await auth.signUpWithEmail(email: form.address, password: form.password)
                if !auth.isAuthenticated, auth.passwordResetMessage != nil {
                    form.finish()
                    form.toggleMode()
                    form.password = ""
                }
            case .reset: await auth.sendPasswordReset(email: form.address)
            case .updatePassword: await auth.updateRecoveredPassword(form.password)
            }
        }
    }
}

struct AccessField<Content: View>: View {
    let title: LocalizedStringKey
    let icon: String
    @ViewBuilder var content: () -> Content
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            Text(title).font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            HStack(spacing: AtlasDesign.Space.related) {
                if !type.isAccessibilitySize {
                    Image(systemName: icon)
                        .foregroundStyle(AtlasDesign.Ink.supporting(contrast))
                        .frame(width: AtlasDesign.Space.group)
                        .accessibilityHidden(true)
                }
                content().font(.body).accessibilityLabel(Text(title))
            }
            .padding(.horizontal, AtlasDesign.Space.inset)
            .padding(.vertical, AtlasDesign.Space.related)
            .frame(minHeight: AtlasDesign.Layout.control)
            .background(AtlasDesign.Ink.recessed, in: .rect(cornerRadius: AtlasDesign.Layout.fieldRadius))
            .overlay {
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: AtlasDesign.Layout.fieldRadius)
                        .strokeBorder(AtlasDesign.Ink.primary)
                }
            }
        }
    }
}

struct AccessNotice: View {
    let message: String
    let failed: Bool
    var body: some View {
        Label {
            Text(message).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(failed ? AtlasDesign.Ink.warning : AtlasDesign.Ink.success)
        }
        .font(AtlasDesign.TypeStyle.support)
        .accessibilityElement(children: .combine)
    }
}
