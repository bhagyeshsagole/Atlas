import SwiftUI

// MARK: - AddContextSheet
// Presented when user taps "Add Context" on a HealthKit workout.
// Offers two paths: paste text (AI parse) or manual entry.

struct AddContextSheet: View {

    let hkWorkout: WorkoutFeedItem
    let userId: UUID
    /// Non-nil when editing existing context
    let existingContext: AtlasWorkoutContext?
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showTextParse = false
    @State private var showManualEntry = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.md) {
                    Spacer().frame(height: Theme.Spacing.sm)

                    // Header
                    GlassEffectContainer {
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            Text(hkWorkout.title)
                                .font(Theme.Font.title2)
                                .foregroundStyle(Theme.textPrimary)
                            Text(formattedDate)
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Theme.Spacing.md)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                    }

                    Text("HOW WOULD YOU LIKE TO ADD CONTEXT?")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .padding(.top, Theme.Spacing.xs)

                    // Option 1: Paste & AI Parse
                    Button {
                        showTextParse = true
                    } label: {
                        optionRow(
                            icon: "sparkles",
                            title: "Paste Workout Notes",
                            subtitle: "AI reads your notes and structures them automatically",
                            accentColor: Theme.accentSecondary
                        )
                    }
                    .buttonStyle(.plain)

                    // Option 2: Log Exercises Manually
                    Button {
                        showManualEntry = true
                    } label: {
                        optionRow(
                            icon: "dumbbell.fill",
                            title: "Log Exercises Manually",
                            subtitle: "Add exercises, sets, reps and weights by hand",
                            accentColor: Theme.accentLifting
                        )
                    }
                    .buttonStyle(.plain)

                    Spacer().frame(height: Theme.Spacing.xl)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle(existingContext != nil ? "Edit Context" : "Add Context")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .tint(Theme.accent)
                }
            }
            .sheet(isPresented: $showTextParse) {
                WorkoutTextParseView(
                    hkWorkout: hkWorkout,
                    userId: userId,
                    existingContext: existingContext
                ) {
                    onSaved()
                    dismiss()
                }
                .presentationBackground(Color.black)
            }
            .sheet(isPresented: $showManualEntry) {
                HKWorkoutManualEntrySheet(
                    hkWorkout: hkWorkout,
                    userId: userId
                ) {
                    onSaved()
                    dismiss()
                }
                .presentationBackground(Color.black)
            }
        }
        .presentationBackground(Theme.background)
    }

    // MARK: - Helpers

    private var formattedDate: String {
        let f = DateFormatter.cached("EEEE, MMMM d, yyyy")
        return f.string(from: hkWorkout.startedAt)
    }

    @ViewBuilder
    private func optionRow(icon: String, title: String, subtitle: String, accentColor: Color) -> some View {
        GlassEffectContainer {
            HStack(spacing: Theme.Spacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                        .fill(accentColor.opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: icon)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(accentColor)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(subtitle)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary.opacity(0.5))
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }
}
