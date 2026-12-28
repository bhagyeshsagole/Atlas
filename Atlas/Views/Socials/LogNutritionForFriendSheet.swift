import SwiftUI
import Auth

struct LogNutritionForFriendSheet: View {

    let preselectedFriend: FriendProfile?

    init(friend: FriendProfile? = nil) {
        self.preselectedFriend = friend
    }

    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss

    private var social = SocialService.shared

    @State private var selectedFriendId: String? = nil
    @State private var description = ""
    @State private var mealType = "lunch"
    @State private var calories = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var message = ""
    @State private var isSending = false
    @State private var sent = false
    @State private var error: String? = nil

    private let mealTypes = ["breakfast","lunch","dinner","snack","pre_workout","post_workout"]

    private var userId: String {
        guard case .authenticated(let user) = auth.authState else { return "" }
        return user.id.uuidString.lowercased()
    }

    var body: some View {
        NavigationStack {
            ZStack { AtlasRoom()
                ScrollView {
                    VStack(spacing: Theme.Spacing.lg) {
                        // Friend picker
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            Text("For Friend").font(Theme.Font.caption).fontWeight(.semibold)
                                .foregroundStyle(Theme.textSecondary)
                            if social.friends.isEmpty && preselectedFriend == nil {
                                Text("No friends yet").font(Theme.Font.micro)
                                    .foregroundStyle(Theme.textSecondary)
                            } else {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: Theme.Spacing.sm) {
                                        ForEach(social.friends) { f in
                                            if let p = f.profile {
                                                friendChip(p, selected: selectedFriendId == p.id) {
                                                    selectedFriendId = p.id
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Meal details
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            Text("Meal").font(Theme.Font.caption).fontWeight(.semibold)
                                .foregroundStyle(Theme.textSecondary)

                            TextField("What did they eat?", text: $description)
                                .font(Theme.Font.callout).foregroundStyle(Theme.textPrimary)
                                .padding(Theme.Spacing.sm)
                                .background(Theme.cardBackground,
                                            in: RoundedRectangle(cornerRadius: Theme.Radius.sm))

                            // Meal type picker
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: Theme.Spacing.sm) {
                                    ForEach(mealTypes, id: \.self) { m in
                                        Button { mealType = m } label: {
                                            Text(m.replacingOccurrences(of: "_", with: " ").capitalized)
                                                .font(Theme.Font.micro).fontWeight(.semibold)
                                                .foregroundStyle(mealType == m ? Theme.onAccent : Theme.textSecondary)
                                                .padding(.horizontal, 12).padding(.vertical, 6)
                                                .background(mealType == m ? Theme.accent : Theme.cardBackground,
                                                            in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        // Macros
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            Text("Macros (optional)").font(Theme.Font.caption).fontWeight(.semibold)
                                .foregroundStyle(Theme.textSecondary)
                            HStack(spacing: Theme.Spacing.sm) {
                                macroField("Calories", text: $calories, color: Theme.accent)
                                macroField("Protein g", text: $protein, color: Theme.metricHRV)
                                macroField("Carbs g",   text: $carbs,   color: Theme.metricSleep)
                                macroField("Fat g",     text: $fat,     color: Theme.metricRHR)
                            }
                        }

                        // Note
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            Text("Note (optional)").font(Theme.Font.caption).fontWeight(.semibold)
                                .foregroundStyle(Theme.textSecondary)
                            TextField("e.g. Ate this after our workout", text: $message, axis: .vertical)
                                .font(Theme.Font.callout).foregroundStyle(Theme.textPrimary)
                                .padding(Theme.Spacing.sm)
                                .background(Theme.cardBackground,
                                            in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                                .lineLimit(3, reservesSpace: true)
                        }

                        if let err = error {
                            Text(err).font(Theme.Font.micro).foregroundStyle(Theme.readinessRed)
                        }

                        Button { Task { await send() } } label: {
                            Group {
                                if isSending { ProgressView().tint(Theme.onAccent) }
                                else if sent { Label("Sent!", systemImage: "checkmark").font(Theme.Font.rounded(16, weight: .bold)) }
                                else { Text("Send to Friend").font(Theme.Font.rounded(16, weight: .bold)) }
                            }
                        }
                        .foregroundStyle(Theme.onAccent).frame(maxWidth: .infinity).frame(height: 50)
                        .background(canSend ? Theme.accent : Theme.textSecondary.opacity(0.3),
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                        .disabled(!canSend || isSending || sent)
                    }
                    .padding(Theme.Spacing.md)
                }
            }
            .navigationTitle("Share Food Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Theme.accent)
                }
            }
            .onAppear {
                if let f = preselectedFriend { selectedFriendId = f.id }
            }
        }
    }

    private func friendChip(_ p: FriendProfile, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle().fill(Theme.accent.opacity(0.2)).frame(width: 26, height: 26)
                    .overlay(Text(p.initial).font(Theme.Font.rounded(11, weight: .bold)).foregroundStyle(Theme.accent))
                Text(p.displayTitle).font(Theme.Font.micro).fontWeight(.semibold)
                    .foregroundStyle(selected ? Theme.onAccent : Theme.textPrimary)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(selected ? Theme.accent : Theme.cardBackground, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func macroField(_ label: String, text: Binding<String>, color: Color) -> some View {
        VStack(spacing: 3) {
            TextField("0", text: text)
                .font(Theme.Font.rounded(16, weight: .bold))
                .foregroundStyle(color)
                .multilineTextAlignment(.center)
                .keyboardType(.numberPad)
                .padding(.vertical, Theme.Spacing.sm)
                .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.sm))
            Text(label).font(Theme.Font.rounded(9, weight: .medium)).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var canSend: Bool { selectedFriendId != nil && !description.trimmingCharacters(in: .whitespaces).isEmpty }

    private func send() async {
        guard let toId = selectedFriendId else { return }
        isSending = true
        let df = DateFormatter.cached("yyyy-MM-dd")
        let payload = NutritionSharePayload(
            description: description.trimmingCharacters(in: .whitespaces),
            meal_type: mealType,
            date: df.string(from: Date()),
            calories: Int(calories),
            protein_g: Double(protein),
            carbs_g: Double(carbs),
            fat_g: Double(fat)
        )
        do {
            try await social.sendShare(toUserId: toId, fromUserId: userId,
                payload: .nutrition(payload), shareType: .nutrition,
                message: message.isEmpty ? nil : message)
            sent = true
            try? await Task.sleep(for: .seconds(1.5))
            dismiss()
        } catch { self.error = "Failed to send." }
        isSending = false
    }
}
