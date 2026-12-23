import OSLog
import SwiftUI
import Combine

// MARK: - ActiveBouldingView
// Full-screen bouldering session inspired by a gradient "hero" card:
//   • grade system + grade picker sit above the hero card
//   • hero card shows the chosen grade in its own difficulty gradient
//   • swipe the hero card horizontally to cycle the route (hold) colour
//   • Project / Send / Flash buttons log the climb in one tap

struct ActiveBouldingView: View {

    let logger: ClimbingLoggerService
    let userId: UUID
    let onFinish: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(ClimbingSessionManager.self) private var climbingSession

    @State private var selectedGradeIndex: Int = 4
    @State private var selectedColor: String? = nil
    @State private var attemptCount: Int = 1
    @State private var showDiscardSheet = false
    @State private var showSummary = false
    @State private var errorMessage: String? = nil
    @State private var justLogged: ClimbResult? = nil
    @State private var dragOffset: CGFloat = 0

    private let accent = Theme.accentClimbing
    private let colorPills: [String] = ["White", "Yellow", "Orange", "Green", "Blue",
                                        "Red", "Purple", "Brown", "Black", "Pink"]

    // nil == "Any hold"
    private var colorOptions: [String?] { [nil] + colorPills.map { Optional($0) } }
    private var currentColorIndex: Int {
        colorOptions.firstIndex(where: { $0 == selectedColor }) ?? 0
    }

    private func pillColor(_ name: String) -> Color {
        switch name.lowercased() {
        case "white":  return Color.white
        case "yellow": return Color.yellow
        case "orange": return Color.orange
        case "green":  return Color.green
        case "blue":   return Color(red: 0.2, green: 0.5, blue: 1.0)
        case "red":    return Color.red
        case "purple": return Color.purple
        case "brown":  return Color(red: 0.6, green: 0.35, blue: 0.15)
        case "black":  return Color(white: 0.5)
        case "pink":   return Color.pink
        default:       return Color(white: 0.6)
        }
    }

    private var grades: [String] { logger.gradeSystem.grades }

    private var selectedGrade: String {
        grades[safe: selectedGradeIndex] ?? grades.first ?? "V0"
    }

    /// 0…1 difficulty position of the selected grade — drives the hero gradient.
    private var gradeFraction: Double {
        guard grades.count > 1 else { return 0.5 }
        return Double(selectedGradeIndex) / Double(grades.count - 1)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Ambient glow tinted by the active selection — bleeds behind the glass.
            RadialGradient(
                colors: [heroAccent.opacity(0.45), .clear],
                center: .init(x: 0.5, y: 0.32),
                startRadius: 8,
                endRadius: 340
            )
            .ignoresSafeArea()
            .animation(.smooth(duration: 0.5), value: gradeFraction)

            ScrollView {
                VStack(spacing: Theme.Spacing.md) {
                    Spacer().frame(height: 84) // clear header overlay

                    gradeSystemPicker
                        .padding(.horizontal, 20)

                    gradeSelector

                    heroCard
                        .padding(.horizontal, 20)

                    attemptsRow
                        .padding(.horizontal, 20)

                    resultButtons
                        .padding(.horizontal, 20)

                    if let err = errorMessage {
                        Text(err)
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.readinessRed)
                    }

                    if !logger.climbs.isEmpty {
                        climbsList
                            .padding(.horizontal, 20)
                        statsBar
                            .padding(.horizontal, 20)
                            .padding(.bottom, 40)
                    } else {
                        Spacer().frame(height: 40)
                    }
                }
            }

            // Header overlay
            VStack {
                headerBar
                Spacer()
            }
        }
        .onAppear {
            selectedGradeIndex = logger.gradeSystem.defaultGradeIndex
        }
        .onChange(of: logger.gradeSystem) { _, newSystem in
            selectedGradeIndex = newSystem.defaultGradeIndex
        }
        .confirmationDialog("", isPresented: $showDiscardSheet, titleVisibility: .hidden) {
            Button("Continue in Background") {
                climbingSession.minimise()
            }
            Button("End Session", role: .destructive) {
                onFinish()
            }
            Button("Cancel", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showSummary) {
            BouldingSummaryView(logger: logger) {
                showSummary = false
                onFinish()
            }
            .presentationBackground(Theme.background)
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        ZStack {
            Text(logger.sessionName)
                .font(Theme.Font.rounded(15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)

            HStack {
                Button { showDiscardSheet = true } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(10)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    Task { await finishSession() }
                } label: {
                    if logger.isSaving {
                        ProgressView().tint(Theme.textPrimary).scaleEffect(0.8)
                            .frame(width: 70, height: 34)
                    } else {
                        Text("Finish")
                            .font(Theme.Font.rounded(15, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                    }
                }
                .buttonStyle(.plain)
                .background(accent.opacity(0.25), in: Capsule())
                .disabled(logger.isSaving)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(
            LinearGradient(colors: [Color.black, Color.black.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .top)
        )
    }

    // MARK: - Grade System Picker (segmented, minimal)

    private var gradeSystemPicker: some View {
        HStack(spacing: 4) {
            ForEach(ClimbingGradeSystem.allCases.filter { $0 != .color }) { system in
                let isOn = logger.gradeSystem == system
                Button {
                    withAnimation(.bouncy(duration: 0.25)) { logger.gradeSystem = system }
                } label: {
                    Text(system.displayName)
                        .font(Theme.Font.rounded(13, weight: .semibold))
                        .foregroundStyle(isOn ? .black : Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            Capsule().fill(isOn ? accent : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.06), in: Capsule())
    }

    // MARK: - Grade Selector (sits just above the hero card)

    private var gradeSelector: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(grades.enumerated()), id: \.offset) { idx, grade in
                        let isSelected = idx == selectedGradeIndex
                        let frac = grades.count > 1 ? Double(idx) / Double(grades.count - 1) : 0.5
                        let tint = gradeColorPair(frac).0
                        Button {
                            withAnimation(.bouncy(duration: 0.25)) { selectedGradeIndex = idx }
                            Haptics.selection()
                        } label: {
                            Text(grade)
                                .font(Theme.Font.rounded(isSelected ? 17 : 14,
                                                         weight: isSelected ? .bold : .semibold))
                                .foregroundStyle(isSelected ? .white : Theme.textSecondary)
                                .frame(width: isSelected ? 60 : 46, height: isSelected ? 48 : 40)
                                .background(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .fill(isSelected ? tint.opacity(0.9) : Color.white.opacity(0.05))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(isSelected ? .white.opacity(0.25) : .clear, lineWidth: 1)
                                )
                                .shadow(color: isSelected ? tint.opacity(0.5) : .clear,
                                        radius: 10, y: 4)
                        }
                        .buttonStyle(.plain)
                        .id(idx)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
            }
            .onChange(of: selectedGradeIndex) { _, idx in
                withAnimation { proxy.scrollTo(idx, anchor: .center) }
            }
            .onAppear { proxy.scrollTo(selectedGradeIndex, anchor: .center) }
        }
    }

    // MARK: - Hero Card (grade gradient + swipe-to-pick colour)

    private var heroCard: some View {
        ZStack {
            // Base gradient — follows the chosen route colour, falls back to the grade ramp.
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(LinearGradient(colors: heroGradient,
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            // Depth shading
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(LinearGradient(colors: [.clear, .black.opacity(0.55)],
                                     startPoint: .top, endPoint: .bottom))
            // Glass hairline
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(.white.opacity(0.18), lineWidth: 1)

            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Image(systemName: "hand.draw")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }

                Spacer()

                Text(selectedGrade)
                    .font(.system(size: 88, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: selectedGrade)
                    .offset(x: dragOffset * 0.15)

                // Route colour — set by swiping
                HStack(spacing: 8) {
                    if let c = selectedColor {
                        Circle()
                            .fill(pillColor(c))
                            .frame(width: 13, height: 13)
                            .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 1))
                        Text(c)
                    } else {
                        Image(systemName: "circle.dotted")
                            .font(.system(size: 12, weight: .bold))
                        Text("Any hold")
                    }
                }
                .font(Theme.Font.rounded(15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))

                Spacer()

                // colour position dots
                HStack(spacing: 5) {
                    ForEach(colorOptions.indices, id: \.self) { i in
                        Capsule()
                            .fill(.white.opacity(i == currentColorIndex ? 0.95 : 0.3))
                            .frame(width: i == currentColorIndex ? 16 : 5, height: 5)
                    }
                }
                .animation(.snappy, value: currentColorIndex)
            }
            .padding(22)
        }
        .frame(height: 270)
        .offset(x: dragOffset)
        .gesture(
            DragGesture()
                .onChanged { v in dragOffset = max(-60, min(60, v.translation.width)) }
                .onEnded { v in
                    if v.translation.width < -45 { stepColor(1) }
                    else if v.translation.width > 45 { stepColor(-1) }
                    withAnimation(.spring(duration: 0.35)) { dragOffset = 0 }
                }
        )
        .shadow(color: heroAccent.opacity(0.45), radius: 24, y: 12)
        .animation(.smooth(duration: 0.4), value: selectedColor)
    }

    /// Tint that represents what's currently selected: the route colour if set,
    /// otherwise the grade's difficulty colour.
    private var heroAccent: Color {
        selectedColor.map(pillColor) ?? gradeColorPair(gradeFraction).0
    }

    /// Gradient stops for the hero card.
    private var heroGradient: [Color] {
        if let name = selectedColor {
            let c = pillColor(name)
            return [shade(c, brightness: 0.20, saturation: -0.05),
                    shade(c, brightness: -0.16, saturation: 0.04)]
        }
        let pair = gradeColorPair(gradeFraction)
        return [pair.1, pair.0]
    }

    /// HSB nudge so any route colour produces a light→deep gradient.
    private func shade(_ c: Color, brightness db: CGFloat, saturation ds: CGFloat = 0) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: Double(h),
                     saturation: Double(max(0, min(1, s + ds))),
                     brightness: Double(max(0.08, min(1, b + db))))
    }

    private func stepColor(_ dir: Int) {
        let n = colorOptions.count
        var i = currentColorIndex + dir
        if i < 0 { i = n - 1 }
        if i >= n { i = 0 }
        withAnimation(.spring(duration: 0.35)) { selectedColor = colorOptions[i] }
        Haptics.selection()
    }

    // MARK: - Attempts

    private var attemptsRow: some View {
        HStack {
            Text("ATTEMPTS")
                .font(Theme.Font.rounded(12, weight: .bold))
                .foregroundStyle(Theme.textSecondary)

            Spacer()

            HStack(spacing: 18) {
                Button {
                    if attemptCount > 1 { withAnimation { attemptCount -= 1 }; Haptics.light() }
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(attemptCount > 1 ? Theme.textPrimary : Theme.textSecondary.opacity(0.3))
                        .frame(width: 38, height: 38)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(attemptCount <= 1)

                Text("\(attemptCount)")
                    .font(Theme.Font.rounded(26, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(minWidth: 40)
                    .contentTransition(.numericText())

                Button {
                    withAnimation { attemptCount += 1 }; Haptics.light()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 38, height: 38)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    // MARK: - Result buttons (tap to log)

    private var resultButtons: some View {
        HStack(spacing: 10) {
            ForEach(ClimbResult.allCases) { result in
                let c = resultColor(result)
                let flashing = justLogged == result
                Button {
                    logResult(result)
                } label: {
                    VStack(spacing: 7) {
                        Image(systemName: result.icon)
                            .font(.system(size: 22, weight: .semibold))
                        Text(result.displayName)
                            .font(Theme.Font.rounded(14, weight: .bold))
                    }
                    .foregroundStyle(c)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(c.opacity(flashing ? 0.32 : 0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(c.opacity(flashing ? 0.9 : 0.4), lineWidth: 1.5)
                    )
                    .scaleEffect(flashing ? 1.04 : 1)
                }
                .buttonStyle(.plain)
            }
        }
        .animation(.spring(duration: 0.3), value: justLogged)
    }

    // MARK: - Climbs List

    private var climbsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("TODAY'S CLIMBS (\(logger.climbs.count))")
                .font(Theme.Font.rounded(12, weight: .bold))
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 4)

            VStack(spacing: 6) {
                ForEach(logger.climbs.reversed()) { climb in
                    climbRow(climb)
                }
            }
        }
    }

    @ViewBuilder
    private func climbRow(_ climb: ClimbAttempt) -> some View {
        HStack(spacing: 12) {
            Image(systemName: climb.result.icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(resultColor(climb.result))
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(climb.rawGrade)
                    .font(Theme.Font.rounded(16, weight: .bold))
                    .foregroundStyle(climb.routeColor.map(pillColor) ?? Theme.textPrimary)
                Text("\(climb.attempts) attempt\(climb.attempts == 1 ? "" : "s") · \(climb.result.displayName)")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer()

            if let rc = climb.routeColor {
                Circle()
                    .fill(pillColor(rc))
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(.white.opacity(0.3), lineWidth: 1))
            }

            Button {
                logger.deleteClimb(id: climb.id)
                climbingSession.climbStateChanged()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.readinessRed.opacity(0.7))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Stats Bar

    private var statsBar: some View {
        HStack(spacing: 0) {
            statCell(value: "\(logger.totalSends)", label: "Sends")
            Divider().frame(height: 30).background(Color.white.opacity(0.15))
            statCell(value: "\(logger.totalAttempts)", label: "Attempts")
            if let top = logger.topGrade {
                Divider().frame(height: 30).background(Color.white.opacity(0.15))
                statCell(value: top.components(separatedBy: " · ").first ?? top, label: "Top Send")
            }
        }
        .padding(.vertical, 14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
    }

    @ViewBuilder
    private func statCell(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(Theme.Font.rounded(18, weight: .bold))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Actions

    private func logResult(_ result: ClimbResult) {
        errorMessage = nil
        guard !selectedGrade.isEmpty else {
            errorMessage = "Select a grade first."
            return
        }
        logger.logClimb(grade: selectedGrade, color: selectedColor, attempts: attemptCount, result: result)
        climbingSession.climbStateChanged()
        withAnimation { attemptCount = 1 }   // keep grade & colour for the next climb
        justLogged = result
        Haptics.success()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            if justLogged == result { justLogged = nil }
        }
    }

    private func finishSession() async {
        do {
            _ = try await logger.saveSession(userId: userId)
            climbingSession.climbStateChanged()
            showSummary = true
        } catch {
            errorMessage = "Failed to save: \(error.localizedDescription)"
            AppLogger.workout.error("[Bouldering] save error: \(error)")
        }
    }

    private func resultColor(_ result: ClimbResult) -> Color {
        switch result {
        case .project: return Theme.readinessRed
        case .send:    return Theme.readinessGreen
        case .flash:   return Theme.accentClimbing
        }
    }

    // MARK: - Grade Gradient

    /// Bright→deep colour pair for a 0…1 difficulty position.
    private func gradeColorPair(_ frac: Double) -> (Color, Color) {
        let f = max(0, min(1, frac))
        let base = interpolatedGradeColor(f)
        let bright = interpolatedGradeColor(min(1, f + 0.16))
        return (bright, base)
    }

    private func interpolatedGradeColor(_ frac: Double) -> Color {
        // Difficulty ramp: mint → sky → violet → rose → amber
        let anchors: [Color] = [
            Color(hex: "36E0B0"),
            Color(hex: "4AA8FF"),
            Color(hex: "9B6BFF"),
            Color(hex: "FF5C8A"),
            Color(hex: "FF8A3D")
        ]
        let scaled = frac * Double(anchors.count - 1)
        let i = min(anchors.count - 2, Int(scaled))
        let t = scaled - Double(i)
        return lerpColor(anchors[i], anchors[i + 1], t)
    }

    private func lerpColor(_ a: Color, _ b: Color, _ t: Double) -> Color {
        let ua = UIColor(a), ub = UIColor(b)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        ua.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        ub.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let tt = CGFloat(max(0, min(1, t)))
        return Color(red: Double(r1 + (r2 - r1) * tt),
                     green: Double(g1 + (g2 - g1) * tt),
                     blue: Double(b1 + (b2 - b1) * tt))
    }
}

// MARK: - Array safe subscript

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
