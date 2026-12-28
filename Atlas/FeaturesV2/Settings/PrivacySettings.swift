import SwiftUI

/// Who sees what: friends, blocked people, the AI service and assistants outside the app.
struct PrivacySettings: View {
    let account: UUID
    @State private var service = ProfileService.shared
    @State private var workouts = false
    @State private var meals = false
    @State private var sleep = false
    @State private var problem: String?

    var body: some View {
        AtlasForm {
            Section {
                SettingToggle("Workouts", detail: "With the weights you lift", isOn: shared($workouts))
                SettingToggle("Meals", detail: "What you log, with its nutrition", isOn: shared($meals))
                SettingToggle("Sleep", detail: "Only the hours, never HRV or pulse", isOn: shared($sleep))
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.footnote) }
            } header: { Text("Share with friends") } footer: { Text("Both of you have to share the same kind of data. Either one can stop at any time.") }
            if let stores = AthleteSession.shared.stores, stores.account == account {
                Section {
                    NavigationLink("Sharing by person") { SharingPage(stores: stores) }
                    NavigationLink("Blocked people") { BlockedPage(stores: stores) }
                }
                Section {
                    NavigationLink("What Atlas may send") { AskChoices(stores: stores) }
                    NavigationLink("Assistants that can read") { AssistantsPage(stores: stores) }
                }
            }
            HealthAnalysisControl(account: account)
        }
        .navigationTitle("Privacy and sharing").navigationBarTitleDisplayMode(.inline)
        .task {
            await service.load(userId: account)
            read()
        }
    }

    /// Accounts without a saved choice stay private.
    private func read() {
        let profile = service.profile, isChosen = profile?.sharing_consent_at != nil
        (workouts, meals, sleep) = (isChosen && profile?.share_workouts ?? false, isChosen && profile?.share_meals ?? false, isChosen && profile?.share_sleep ?? false)
    }

    /// Only a tap saves. Reading the saved choice doesn't.
    private func shared(_ value: Binding<Bool>) -> Binding<Bool> {
        Binding { value.wrappedValue } set: { isOn in
            value.wrappedValue = isOn
            HapticPlayer.shared.play(.tick)
            Task {
                do {
                    try await service.setSharing(userId: account, shareWorkouts: workouts, shareMeals: meals, shareSleep: sleep)
                    problem = nil
                } catch {
                    read()
                    problem = error.localizedDescription
                }
            }
        }
    }
}
