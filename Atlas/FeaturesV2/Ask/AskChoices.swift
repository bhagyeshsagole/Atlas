import SwiftUI

/// Everything the chat may send and keep. Each one is off until the person turns it on, except the history on this phone.
struct AskChoices: View {
    let stores: AthleteStores
    @State private var deletes = false
    @Environment(\.dismiss) private var dismiss
    private var ask: AskStore { stores.ask }

    var body: some View {
        AtlasForm {
            Section {
                Toggle("Answer questions and read entries", isOn: Binding { ask.askingAllowed != nil } set: { ask.allow(asking: $0) }).accessibilityIdentifier("ask.consent.questions")
            } footer: {
                Text("Sends your message, a meal photo you add, and the training and food numbers an answer needs to Claude, an AI service made by Anthropic." + since(ask.askingAllowed))
            }
            Section {
                Toggle("Include sleep and body data", isOn: Binding { ask.healthAllowed != nil } set: { ask.allow(health: $0) }).disabled(ask.askingAllowed == nil).accessibilityIdentifier("ask.consent.health")
            } footer: {
                Text("Adds sleep, HRV, resting pulse, breathing, weight and workouts from Apple Health. Without it, answers come from training and food alone. Turning this off also ends the open conversation." + (stores.recovery.readsStrap ? " A WHOOP workout that you add to your log counts as yours." : "") + since(ask.healthAllowed))
            }
            if stores.recovery.readsStrap { Section { StrapUseToggle(stores: stores, use: .ask) } }
            Section {
                Toggle("Tell Claude about you", isOn: Binding { ask.profileAllowed != nil } set: { ask.allow(profile: $0) }).disabled(ask.askingAllowed == nil).accessibilityIdentifier("ask.consent.profile")
            } footer: {
                Text("Adds your sex, year of birth, height, sports and what you want to get better at, so answers fit you. Your name and email address are never sent." + since(ask.profileAllowed))
            }
            Section {
                Toggle("Keep conversations", isOn: Binding { ask.past.isOn } set: { ask.past.turn(on: $0) }).accessibilityIdentifier("ask.history.keep")
                if !ask.past.threads.isEmpty { Button("Delete all conversations", role: .destructive) { deletes = true }.accessibilityIdentifier("ask.history.deleteAll") }
            } footer: {
                Text("They stay on this phone, outside its backup. Meal photos aren’t kept.")
            }
            Section { Text("Atlas gives fitness insights. It can’t give medical advice.").font(.footnote) }
        }
        .navigationTitle("What Atlas may send").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task { await ask.past.load() }
        .confirmationDialog("Delete all conversations?", isPresented: $deletes, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { ask.startOver(); ask.past.removeAll() }
        } message: { Text("Entries you saved from them stay in your log.") }
    }

    private func since(_ date: Date?) -> String { date.map { " Allowed on \($0.formatted(date: .abbreviated, time: .omitted))." } ?? "" }
}
