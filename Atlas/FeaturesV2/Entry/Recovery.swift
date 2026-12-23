import SwiftUI

struct Recovery: View {
    let auth: AuthViewModel
    @State private var draft = AccessState()
    @FocusState private var focused: AccessState.Field?
    @AccessibilityFocusState private var speakFailure: Bool
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dismiss) private var dismiss

    private typealias Space = AtlasDesign.Space
    private typealias Ink = AtlasDesign.Ink
    private var busy: Bool { auth.isLoading || draft.inFlight != nil }
    private var mismatch: Bool {
        !draft.confirmation.isEmpty && draft.confirmation != draft.password
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.group) {
                        VStack(alignment: .leading, spacing: Space.tight) {
                            Text("Reset password")
                                .font(AtlasDesign.TypeStyle.masthead)
                                .accessibilityAddTraits(.isHeader)
                            Text("Use at least 6 characters.")
                        }

                        VStack(alignment: .leading, spacing: Space.inset) {
                            AccessField(title: "New password", icon: "lock") {
                                SecureField("New password", text: $draft.password,
                                            prompt: Text("6 or more characters").foregroundStyle(Ink.prompt(contrast)))
                                    .textContentType(.newPassword)
                                    .focused($focused, equals: .password)
                                    .submitLabel(.next)
                                    .onSubmit { focused = draft.nextField(after: .password, recovering: true) }
                            }
                            AccessField(title: "Confirm password", icon: "lock") {
                                SecureField("Confirm password", text: $draft.confirmation,
                                            prompt: Text("Repeat password").foregroundStyle(Ink.prompt(contrast)))
                                    .textContentType(.newPassword)
                                    .focused($focused, equals: .confirmation)
                                    .submitLabel(.done)
                                    .onSubmit { save() }
                            }
                        }
                        .disabled(busy)
                        .onChange(of: draft.password) { _, _ in auth.errorMessage = nil }
                        .onChange(of: draft.confirmation) { _, _ in auth.errorMessage = nil }

                        if let error = auth.errorMessage {
                            AccessNotice(message: error, failed: true)
                                .accessibilityFocused($speakFailure)
                                .accessibilityIdentifier("recovery.error")
                        } else if mismatch {
                            AccessNotice(message: String(localized: "The passwords don’t match."), failed: true)
                                .accessibilityIdentifier("recovery.mismatch")
                        } else if !draft.confirmation.isEmpty && draft.password.count < 6 {
                            AccessNotice(message: String(localized: "Enter at least 6 characters."), failed: true)
                                .accessibilityIdentifier("recovery.short")
                        }

                        Button(action: save) {
                            if busy {
                                HStack(spacing: Space.tight) {
                                    ProgressView().tint(Ink.background).accessibilityHidden(true)
                                    Text("Updating password…")
                                }
                            } else {
                                Text("Update password")
                            }
                        }
                        .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: busy))
                        .disabled(!draft.canRecover || busy)
                        .accessibilityIdentifier("recovery.save")
                        .id("save")
                    }
                    .frame(maxWidth: AtlasDesign.Layout.formWidth, alignment: .leading)
                    .padding(.horizontal, AtlasDesign.Layout.gutter(for: width))
                    .padding(.vertical, Space.group)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: auth.errorMessage) { _, message in
                    if message != nil {
                        scroller.scrollTo("save", anchor: .bottom)
                        speakFailure = true
                    }
                }
            }
            .background(Ink.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Ink.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .accessibilityIdentifier("recovery.cancel")
                        .disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .presentationDragIndicator(.visible)
    }

    private func save() {
        guard !busy, draft.begin(.updatePassword) else {
            if !busy { focused = draft.password.count < 6 ? .password : .confirmation }
            return
        }
        focused = nil
        Task { @MainActor in
            defer { draft.finish() }
            await auth.updateRecoveredPassword(draft.password)
        }
    }
}
