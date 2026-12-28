import SwiftUI

/// A microphone that writes what someone says into a text. It listens on the phone where the language allows it.
struct DictationButton: View {
    @Binding var text: String
    /// Called when listening ends, so a page can read the words at once.
    var done: () -> Void = {}
    @StateObject private var speech = MealSpeechTranscriber()
    @State private var before = ""
    @State private var asks = false
    @State private var problem: String?

    var body: some View {
        Button(speech.isRecording ? "Stop listening" : "Speak", systemImage: speech.isRecording ? "stop.fill" : "mic", action: toggle)
            .accessibilityIdentifier("dictation")
            .onChange(of: speech.transcript) { _, words in if !words.isEmpty { text = before.isEmpty ? words : before + " " + words } }
            .onChange(of: speech.isRecording) { _, isOn in if !isOn, !speech.transcript.isEmpty { done() } }
            .onChange(of: speech.errorMessage) { _, error in if let error, speech.transcript.isEmpty { problem = error } }
            .onDisappear { speech.cancelRecording() }
            .alert("Speak instead of typing?", isPresented: $asks) {
                Button("Continue") {
                    Task {
                        if await MealPermissionManager.shared.request(.voiceDictation) { listen() } else { problem = "Allow the microphone and speech recognition for Atlas in Settings to speak instead of typing." }
                    }
                }
                Button("Not now", role: .cancel) {}
            } message: { Text("Atlas uses the microphone and speech recognition to write down what you say. Your phone does that itself where it knows your language, and Apple’s service does it otherwise. You can type instead.") }
            .alert("Couldn’t listen", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
                if MealPermissionManager.shared.status(for: .voiceDictation) == .denied { Button("Open Settings") { MealPermissionManager.shared.openSettings() } }
                Button("OK", role: .cancel) {}
            } message: { Text(problem ?? "") }
    }

    private func toggle() {
        if speech.isRecording {
            speech.cancelRecording()
            HapticPlayer.shared.play(.tick)
            return
        }
        switch MealPermissionManager.shared.status(for: .voiceDictation) {
        case .authorized: listen()
        case .notDetermined: asks = true
        default: problem = "Allow the microphone and speech recognition for Atlas in Settings to speak instead of typing."
        }
    }

    private func listen() {
        before = text.trimmed
        speech.start()
        HapticPlayer.shared.play(.tick)
    }
}
