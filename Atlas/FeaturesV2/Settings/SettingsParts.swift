import SwiftUI

/// A switch with one line about what it does.
struct SettingToggle: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        (self.title, self.detail) = (title, detail)
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
            }
        }
    }
}

/// A labeled field with its unit, and what is wrong with the text if it can't be saved.
struct SettingField: View {
    let title: String
    let hint: String
    @Binding var text: String
    var unit: String?
    var keys = UIKeyboardType.decimalPad
    var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The field speaks its own name, so VoiceOver doesn't say the title twice.
            LabeledContent {
                HStack(spacing: 6) {
                    TextField(hint, text: $text).keyboardType(keys).multilineTextAlignment(.trailing).monospacedDigit().accessibilityLabel(title)
                    if let unit { Text(unit).foregroundStyle(AtlasDesign.Ink.secondary) }
                }
            } label: { Text(title).accessibilityHidden(true) }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.footnote) }
        }
    }
}

/// The button that finishes a form. It stands on its own under the last group.
struct FormAction: View {
    let title: String
    let isReady: Bool
    let id: String
    let run: () -> Void

    init(_ title: String, isReady: Bool = true, id: String = "", run: @escaping () -> Void) { (self.title, self.isReady, self.id, self.run) = (title, isReady, id, run) }

    var body: some View {
        Section {
            Button(title, action: run).buttonStyle(AtlasActionStyle(emphasis: .primary)).disabled(!isReady).accessibilityIdentifier(id)
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        }
    }
}

/// Saves the form, says so for two seconds, and says what went wrong.
struct SaveRow: View {
    let title: String
    let save: () async throws -> Void
    @State private var isSaving = false
    @State private var isSaved = false
    @State private var problem: String?

    init(_ title: String, save: @escaping () async throws -> Void) { (self.title, self.save) = (title, save) }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            Button(isSaved ? "Saved" : title) {
                isSaving = true
                Task {
                    defer { isSaving = false }
                    do {
                        try await save()
                        (problem, isSaved) = (nil, true)
                        HapticPlayer.shared.play(.confirm)
                        try? await Task.sleep(for: .seconds(2))
                        isSaved = false
                    } catch { problem = error.localizedDescription }
                }
            }
            .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isSaving && !isSaved)).disabled(isSaving)
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.footnote) }
        }
        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
    }
}

/// Why a form can't be saved yet.
struct FormProblem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// A form of the settings opened from another page.
struct FormSheet<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack { content.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
            .tint(AtlasDesign.Ink.primary)
            .presentationBackground { AtlasRoom(isCalm: true) }
    }
}
