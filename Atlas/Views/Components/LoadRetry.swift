import SwiftUI

/// A failed refresh leaves the last successful result on screen.
struct LoadRetry: View {
    let message: String
    let action: @MainActor () async -> Void
    @State private var retrying = false

    init(_ message: String, action: @escaping @MainActor () async -> Void) {
        self.message = message
        self.action = action
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Button(retrying ? "Trying again…" : "Try again") {
                guard !retrying else { return }
                retrying = true
                Task {
                    defer { retrying = false }
                    await action()
                }
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .buttonStyle(WordsStyle())
            .disabled(retrying)
            .accessibilityHint(message)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.Spacing.xs)
        .accessibilityElement(children: .contain)
    }
}
