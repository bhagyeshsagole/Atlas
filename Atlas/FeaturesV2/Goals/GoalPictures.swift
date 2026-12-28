import Foundation

extension GoalPlan.Kind {
    /// The two cool hues of a goal, from its first week to its last.
    var hues: (from: DotRole, to: DotRole) {
        switch self { case .sleep: (.sleep, .energy); case .weight: (.energy, .protein); case .run: (.training, .protein); case .lift: (.goalStep, .training) }
    }

    var symbol: String { switch self { case .sleep: "moon"; case .weight: "scalemass"; case .run: "stopwatch"; case .lift: "dumbbell" } }
}

extension DotPicture {
    /// A goal that grows by one layer each week. The middle is the start, the edge is the goal. Marks turn warm only when the body answered.
    static func goal(_ plan: GoalPlan, palette: DotPalette) -> DotPicture {
        let count = max(plan.weeks.count, 1), hues = plan.kind.hues
        let radius = (Double(count) + 1.5) / cos(PentagonGrid.fifth / 2), reach = Int(radius.rounded(.up))
        let width = radius * 1.902 + 0.4, height = radius * 1.809 + 0.4
        let running = plan.weeks.last { $0.result == .running }?.number ?? 0
        var dots: [Dot] = []
        for y in -reach...reach {
            for x in -reach...reach {
                let place = PentagonGrid.distance(Double(x), Double(y)) * cos(PentagonGrid.fifth / 2)
                guard place <= Double(count) + 1.5 else { continue }
                let layer = place < 1.95 ? 0 : min(max(Int(place - 0.5), 1), count)
                let turn = (atan2(Double(x), -Double(y)) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1), light = 0.5 - (Double(x) * 0.5 + Double(y) * 0.86) / radius / 2
                var dot = Dot(x: Double(x) + width / 2, y: Double(y) + radius + 0.2, tone: .ink, gray: 0.3, part: layer, order: (Double(layer) + turn) / Double(count + 1), reach: place / Double(count + 1))
                if layer == 0 {
                    (dot.tone, dot.gray, dot.isBody, dot.lit) = (palette.tone(.breathing, 0.42 + 0.14 * light), DotRole.breathing.gray, true, 1)
                } else {
                    let week = plan.weeks[layer - 1], slots = max(week.slots.count, 1), share = Double(layer - 1) / Double(max(count - 1, 1))
                    let slot = min(Int(turn * Double(slots)), slots - 1), isDone = week.slots.indices.contains(slot) && week.slots[slot] == .done
                    if let mark = week.mark {
                        let role: DotRole = layer == count ? .breathing : .hrv
                        dot.isBody = mark.isReached || !isDone
                        dot.tone = dot.isBody ? palette.tone(role, 0.4 + 0.16 * light) : palette.tone(share < 0.5 ? hues.from : hues.to, 0.36 + 0.3 * light)
                        dot.gray = dot.isBody ? role.gray : 0.3
                        dot.lit = mark.isReached || isDone ? 1 : 0
                        dot.hint = layer >= running && dot.lit == 0 ? 0.62 : 0.2
                    } else {
                        dot.tone = palette.tone(hues.from, 0.34 + 0.3 * light).mixed(with: palette.tone(hues.to, 0.4 + 0.3 * light), share)
                        // Every other layer is a little lighter, so weeks can be told apart without color.
                        dot.gray = layer.isMultiple(of: 2) ? 0.4 : 0.24
                        dot.lit = isDone ? 1 : 0
                        dot.hint = layer == running ? 0.6 : 0
                    }
                }
                dots.append(dot)
            }
        }
        return DotPicture(dots: dots, width: width, height: height)
    }

    // MARK: - Today's step

    static func step(_ picture: StepPicture, kind: GoalPlan.Kind, palette: DotPalette) -> DotPicture {
        let hues = kind.hues
        switch picture {
        case .night(let night): return .night(night, palette: palette)
        case .energyGap(let energy): return .gap(energy, palette: palette)
        case .weighIns(let days):
            // Seven mornings. A weighing lights its place, and nobody can read a number from it.
            return columns(days.map { Column($0 == nil ? nil : 1, .hrv) }, rows: 4, thick: 4, gap: 2, palette: palette)
        case .intervals(let parts): return .session(parts, hues: hues, palette: palette)
        case .sets(let sets): return .sets(sets, hues: hues, palette: palette)
        }
    }

    /// The plan in the upper rows, the usual night in the last one. The band starts at 8 pm.
    static func night(_ night: StepPicture.Night, palette: DotPalette) -> DotPicture {
        let start = min(night.lightsLow, night.usualBed ?? night.bed) - 90, end = max(night.wake, night.usualWake ?? night.wake) + 1_440 + 60, columns = 40
        func column(_ minutes: Int) -> Int { Int((Double(minutes - start) / Double(max(end - start, 1)) * Double(columns)).rounded()) }
        let low = column(night.lightsLow), bed = column(night.bed), wake = column(night.wake + 1_440)
        return grid(columns: columns, rows: 6, palette: palette) { x, y in
            if y == 5 {
                guard let usualBed = night.usualBed, let usualWake = night.usualWake else { return Cell(.hrv) }
                return Cell(.hrv, lit: x >= column(usualBed) && x < column(usualWake + 1_440) ? 1 : 0)
            }
            // Lights go low like a ramp, then the night is a full band.
            let ramp = bed > low ? Double(x - low) / Double(bed - low) : 1, isOn = x >= low && x < wake && Double(5 - y) <= max(1, ramp * 5)
            return Cell(x < bed ? .sleep : .energy, lit: isOn ? 1 : 0, shade: x < bed ? 0.42 : 0.4 + 0.2 * Double(x - bed) / Double(max(wake - bed, 1)))
        }
    }

    /// What the body uses on top, what was eaten below it, and the planned gap between the two.
    static func gap(_ energy: StepPicture.Energy, palette: DotPalette) -> DotPicture {
        let most = Double(max(energy.burned, energy.target, energy.eaten ?? 0, 1)), columns = 27
        func filled(_ value: Int) -> Int { Int((Double(value) / most * Double(columns)).rounded()) }
        let eaten = filled(energy.eaten ?? 0), target = filled(energy.target), burned = filled(energy.burned)
        return grid(columns: columns, rows: 5, palette: palette) { x, y in
            y == 2 ? nil : y < 2 ? Cell(.hrv, lit: x < burned ? 1 : 0) : Cell(.energy, lit: x < eaten ? 1 : 0, hint: x < target ? 0.6 : 0)
        }
    }

    /// Fast parts stand tall, breaks are low.
    static func session(_ parts: [StepPicture.Segment], hues: (from: DotRole, to: DotRole), palette: DotPalette) -> DotPicture {
        let columns = 40, all = Double(max(parts.map(\.seconds).reduce(0, +), 1))
        var heights: [(Int, StepPicture.Segment.Effort)] = []
        var passed = 0.0
        for part in parts {
            let from = Int((passed / all * Double(columns)).rounded())
            passed += Double(part.seconds)
            let to = max(Int((passed / all * Double(columns)).rounded()), from + 1), height = switch part.effort { case .rest: 1; case .easy: 2; case .steady: 4; case .hard: 6 }
            heights += Array(repeating: (height, part.effort), count: to - from)
        }
        return grid(columns: columns, rows: 6, palette: palette) { x, y in
            guard heights.indices.contains(x) else { return Cell(hues.from) }
            return Cell(heights[x].1 == .hard ? hues.to : hues.from, lit: 6 - y <= heights[x].0 ? 1 : 0, shade: heights[x].1 == .hard ? 0.42 : 0.6)
        }
    }

    /// One dot for each rep, in blocks of a set. Warm-up sets are lower and lighter.
    static func sets(_ sets: [StepPicture.SetBlock], hues: (from: DotRole, to: DotRole), least: Int = 24, palette: DotPalette) -> DotPicture {
        let tall = 6
        var columns: [(count: Int, isWarmup: Bool, set: Int)?] = []
        for (index, set) in sets.enumerated() {
            if index > 0 { columns.append(nil) }
            let high = set.isWarmup ? 3 : tall
            var left = max(set.reps, 1)
            while left > 0 { columns.append((min(left, high), set.isWarmup, index)); left -= high }
        }
        return grid(columns: max(columns.count, least), rows: tall, palette: palette) { x, y in
            guard columns.indices.contains(x) else { return Cell(hues.from) }
            guard let column = columns[x] else { return nil }
            return Cell(column.isWarmup ? hues.from : hues.to, lit: tall - y <= column.count ? 1 : 0, part: column.set, shade: column.isWarmup ? 0.68 : 0.42)
        }
    }

    // MARK: - The proof

    /// One warm column for each week. The faint steps are the plan, and without it the top row is the goal.
    static func proof(_ plan: GoalPlan, outline: GoalOutline? = nil, palette: DotPalette) -> DotPicture {
        let span = plan.target - plan.start, rows = 8
        func share(_ value: Double) -> Double { span == 0 ? 1 : min(max((value - plan.start) / span * 0.875 + 0.125, 0.125), 1) }
        return columns(plan.weeks.map { week in
            let expected = outline?.weeks.first { $0.number == week.number }.map { share($0.expected) }
            return Column(week.measured.map(share), week.number == plan.weeks.count ? .breathing : .hrv, usual: expected.map { 0...$0 } ?? 0.9...1, part: week.number)
        }, rows: rows, thick: plan.weeks.count > 10 ? 2 : 3, gap: 1, palette: palette)
    }
}
