import SwiftUI
import Supabase

struct NutritionShareReviewSheet: View {

    let share: SocialShare
    @State var payload: NutritionSharePayload
    let userId: String

    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var saved = false
    @State private var error: String? = nil

    private let mealTypes = ["breakfast","lunch","dinner","snack","pre_workout","post_workout"]

    var body: some View {
        NavigationStack {
            ZStack { Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: Theme.Spacing.lg) {
                        senderBanner

                        Text("Review the meal your friend logged for you. Make any changes, then tap Accept.")
                            .font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)

                        // Description
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            Text("Meal").font(Theme.Font.caption).fontWeight(.semibold)
                                .foregroundStyle(Theme.textSecondary)
                            TextField("Description", text: $payload.description, axis: .vertical)
                                .font(Theme.Font.callout).foregroundStyle(Theme.textPrimary)
                                .padding(Theme.Spacing.sm)
                                .background(Theme.cardBackground,
                                            in: RoundedRectangle(cornerRadius: Theme.Radius.sm))
                        }

                        // Meal type
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            Text("Meal Type").font(Theme.Font.caption).fontWeight(.semibold)
                                .foregroundStyle(Theme.textSecondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: Theme.Spacing.sm) {
                                    ForEach(mealTypes, id: \.self) { m in
                                        Button { payload.meal_type = m } label: {
                                            Text(m.replacingOccurrences(of: "_", with: " ").capitalized)
                                                .font(Theme.Font.micro).fontWeight(.semibold)
                                                .foregroundStyle(payload.meal_type == m ? .black : Theme.textSecondary)
                                                .padding(.horizontal, 12).padding(.vertical, 6)
                                                .background(payload.meal_type == m ? Theme.accent : Theme.cardBackground,
                                                            in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        // Macros grid
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            Text("Macros").font(Theme.Font.caption).fontWeight(.semibold)
                                .foregroundStyle(Theme.textSecondary)
                            HStack(spacing: Theme.Spacing.sm) {
                                macroEditor("Cal", value: Binding(
                                    get: { payload.calories.map(Double.init) },
                                    set: { payload.calories = $0.map(Int.init) }
                                ), color: Theme.accent)
                                macroEditor("Protein g", value: $payload.protein_g, color: Theme.metricHRV)
                                macroEditor("Carbs g",   value: $payload.carbs_g,   color: Theme.metricSleep)
                                macroEditor("Fat g",     value: $payload.fat_g,     color: Theme.metricRHR)
                            }
                        }

                        if let err = error {
                            Text(err).font(Theme.Font.micro).foregroundStyle(Theme.readinessRed)
                        }

                        HStack(spacing: Theme.Spacing.sm) {
                            Button {
                                Task { try? await SocialService.shared
                                    .respondToShare(shareId: share.id, accept: false, userId: userId)
                                    dismiss()
                                }
                            } label: {
                                Text("Decline").font(Theme.Font.rounded(16, weight: .semibold))
                                    .foregroundStyle(Theme.textSecondary)
                                    .frame(maxWidth: .infinity).frame(height: 50)
                                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                            }
                            .buttonStyle(.plain)

                            Button { Task { await accept() } } label: {
                                Group {
                                    if isSaving { ProgressView().tint(.black) }
                                    else if saved { Label("Saved!", systemImage: "checkmark").font(Theme.Font.rounded(16, weight: .bold)) }
                                    else { Text("Accept & Log").font(Theme.Font.rounded(16, weight: .bold)) }
                                }
                            }
                            .foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: 50)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                            .disabled(isSaving || saved)
                        }
                    }
                    .padding(Theme.Spacing.md)
                }
            }
            .navigationTitle("Review Meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Theme.accent)
                }
            }
        }
    }

    private var senderBanner: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "fork.knife").foregroundStyle(Theme.metricHRV)
            Text("Logged for you by \(share.sender?.displayTitle ?? "a friend")")
                .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
            if let msg = share.message {
                Text("· \"\(msg)\"").font(Theme.Font.micro).foregroundStyle(Theme.accent).lineLimit(1)
            }
        }
        .padding(Theme.Spacing.sm)
        .background(Theme.metricHRV.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.sm))
    }

    private func macroEditor(_ label: String, value: Binding<Double?>, color: Color) -> some View {
        VStack(spacing: 3) {
            TextField("0", value: value, format: .number)
                .font(Theme.Font.rounded(16, weight: .bold)).foregroundStyle(color)
                .multilineTextAlignment(.center).keyboardType(.decimalPad)
                .padding(.vertical, Theme.Spacing.sm)
                .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.sm))
            Text(label).font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func accept() async {
        isSaving = true
        let db = SupabaseService.shared.client
        do {
            struct FoodInsert: Encodable {
                let user_id: String; let description: String; let meal_type: String
                let logged_at: String; let calories: Int?; let protein_g: Double?
                let carbs_g: Double?; let fat_g: Double?
            }
            let loggedAt = ISO8601DateFormatter().string(from: Date())
            try await db.from("food_logs")
                .insert(FoodInsert(
                    user_id: userId, description: payload.description,
                    meal_type: payload.meal_type, logged_at: loggedAt,
                    calories: payload.calories, protein_g: payload.protein_g,
                    carbs_g: payload.carbs_g, fat_g: payload.fat_g
                ))
                .execute()

            try await SocialService.shared.respondToShare(shareId: share.id, accept: true, userId: userId)
            saved = true
            try? await Task.sleep(for: .seconds(1.2))
            dismiss()
        } catch {
            self.error = "Failed to log meal."
        }
        isSaving = false
    }
}
