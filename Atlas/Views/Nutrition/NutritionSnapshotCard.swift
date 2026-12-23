import SwiftUI

// MARK: - NutritionSnapshotCard
// Rendered offscreen via ImageRenderer → shared as a PNG.
// Uses gradient + border glass simulation because ImageRenderer renders
// without a compositing context, so glassEffect() cannot be used here.

struct NutritionSnapshotCard: View {

    let dateLabel: String               // "Wed, 3 Jun 2026"  |  "June 2026"
    let dateSubtitle: String?           // nil for day views; "Avg/day" for monthly
    let calories: Int
    let calorieGoal: Int?               // nil → monthly average (no goal line shown)
    let protein: Double
    let carbs: Double
    let fat: Double
    let fiber: Double
    let sugar: Double
    let sodium: Double
    let scoreValue: Int?                // nil → hide score ring
    let scoreLabel: String?
    let scoreColor: Color?
    let statusPhrases: [(String, Color)]

    var body: some View {
        ZStack {

            // ── Deep blue gradient background ──────────────────────────────
            Color.black
            LinearGradient(
                colors: [Color(hex: "2563EB"),
                         Color(hex: "1D4ED8").opacity(0.8),
                         Color(hex: "0B1E45").opacity(0.55),
                         Color.black],
                startPoint: .top, endPoint: .bottom
            )
            // Soft radial bloom at the very top
            RadialGradient(
                colors: [Color(hex: "93C5FD").opacity(0.45), .clear],
                center: .init(x: 0.5, y: 0.0),
                startRadius: 0, endRadius: 340
            )

            VStack(spacing: 0) {

                // ── Brand bar ─────────────────────────────────────────────
                // Monthly: date+subtitle on left, Atlas on right.
                // Day:     Atlas on left, date on right.
                HStack(alignment: .center, spacing: 6) {
                    if let subtitle = dateSubtitle {
                        // Monthly layout
                        VStack(alignment: .leading, spacing: 1) {
                            Text(dateLabel)
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Text(subtitle)
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 12, weight: .black))
                                .foregroundStyle(Color(hex: "93C5FD"))
                            Text("Atlas")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    } else {
                        // Day layout
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 13, weight: .black))
                            .foregroundStyle(Color(hex: "93C5FD"))
                        Text("Atlas")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Spacer()
                        Text(dateLabel)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 18)

                // ── Hero calorie number ────────────────────────────────────
                VStack(spacing: 4) {
                    Text("\(calories)")
                        .font(.system(size: 80, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: Color(hex: "93C5FD").opacity(0.55), radius: 28)
                        .frame(maxWidth: .infinity)
                    Text("Calories")
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.72))
                    if let goal = calorieGoal {
                        Text("of \(goal) kcal goal")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.42))
                    }
                }
                .padding(.bottom, 22)

                // ── Macros: Protein · Carbs · Fat ─────────────────────────
                HStack(spacing: 8) {
                    macroCard("Protein", "\(Int(protein.rounded()))g",  Theme.metricProtein)
                    macroCard("Carbs",   "\(Int(carbs.rounded()))g",    Theme.metricCarbs)
                    macroCard("Fat",     "\(Int(fat.rounded()))g",      Theme.metricFat)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 8)

                // ── Micros: Fiber · Sugar · Sodium ────────────────────────
                HStack(spacing: 8) {
                    macroCard("Fiber",  "\(Int(fiber.rounded()))g",   Theme.metricSleep)
                    macroCard("Sugar",  "\(Int(sugar.rounded()))g",   Theme.readinessRed)
                    macroCard("Sodium", "\(Int(sodium.rounded()))mg", Theme.readinessYellow)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)

                // ── Atlas score (day snapshots only, when data exists) ─────
                if let score = scoreValue,
                   let label = scoreLabel,
                   let color = scoreColor,
                   !statusPhrases.isEmpty {
                    scoreCard(score: score, label: label, color: color)
                        .padding(.horizontal, 18)
                }

                Spacer(minLength: 0)

                // ── "Logged with Atlas" footer ─────────────────────────────
                HStack(spacing: 5) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.38))
                    Text("Logged with Atlas")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.34))
                }
                .padding(.bottom, 20)
            }
        }
        .frame(width: 400, height: 560)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        // Subtle outer glow on the card itself
        .shadow(color: Color(hex: "2563EB").opacity(0.5), radius: 40, y: 20)
    }

    // MARK: - Macro card (liquid glass simulation for ImageRenderer)

    private func macroCard(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 5) {
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background {
            ZStack {
                // Frosted glass gradient base
                LinearGradient(
                    colors: [Color.white.opacity(0.18), Color.white.opacity(0.07)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                // Inner top-edge highlight (glass refraction illusion)
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color.white.opacity(0.16), Color.clear],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: 12)
                    Spacer()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.30), Color.white.opacity(0.06)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }

    // MARK: - Score card (glass simulation)

    private func scoreCard(score: Int, label: String, color: Color) -> some View {
        HStack(alignment: .center, spacing: 14) {
            // Ring
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.14), lineWidth: 6)
                    .frame(width: 58, height: 58)
                Circle()
                    .trim(from: 0, to: CGFloat(score) / 100)
                    .stroke(
                        LinearGradient(colors: [color, color.opacity(0.65)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .frame(width: 58, height: 58)
                Text("\(score)")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(label)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(color.opacity(0.20), in: Capsule())

                ForEach(Array(statusPhrases.prefix(3).enumerated()), id: \.offset) { _, phrase in
                    HStack(spacing: 5) {
                        Circle().fill(phrase.1).frame(width: 5, height: 5)
                        Text(phrase.0)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                LinearGradient(
                    colors: [Color.white.opacity(0.15), Color.white.opacity(0.06)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color.white.opacity(0.12), Color.clear],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: 12)
                    Spacer()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.28), Color.white.opacity(0.06)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }
}
