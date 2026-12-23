import Foundation

enum ChartRange: String, Codable, CaseIterable, Identifiable, Sendable {
    case day, week, month, quarter, year, allTime
    var id: Self { self }

    func start(before end: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .day: calendar.date(byAdding: .day, value: -1, to: end)
        case .week: calendar.date(byAdding: .day, value: -7, to: end)
        case .month: calendar.date(byAdding: .month, value: -1, to: end)
        case .quarter: calendar.date(byAdding: .month, value: -3, to: end)
        case .year: calendar.date(byAdding: .year, value: -1, to: end)
        case .allTime: nil
        }
    }
}

/// A line that can be drawn and scrubbed without dropping frames, however long the history is.
struct ChartSeries: Equatable, Sendable {
    struct Point: Equatable, Identifiable, Sendable {
        let date: Date
        let value: Double
        /// Starts a new line. Missing days stay missing and are never drawn as zero.
        var startsAfterGap = false
        var id: Date { date }
    }

    let points: [Point]
    let low: Double?
    let high: Double?
    let average: Double?
    /// How many readings are behind the points.
    let readings: Int

    /// `limit` is the number of points on screen, about one for every two points of width. `gap` is the longest pause inside a line.
    init(_ readings: [(date: Date, value: Double)], range: ChartRange, end: Date, limit: Int = 200, gap: TimeInterval = 2.5 * 86_400, calendar: Calendar = .current) {
        let start = range.start(before: end, calendar: calendar)
        let used = readings.filter { $0.value.isFinite && $0.date <= end && (start == nil || $0.date > start!) }.sorted { $0.date < $1.date }
        var points = Self.thin(used, to: max(3, limit)).map { Point(date: $0.date, value: $0.value) }
        // Gaps are read from the full history. Thinning would make its own.
        var breaks: [Date] = []
        for (a, b) in zip(used, used.dropFirst()) where b.date.timeIntervalSince(a.date) > gap { breaks.append(b.date) }
        var next = breaks[...]
        for index in points.indices.dropFirst() {
            while let first = next.first, first <= points[index].date {
                if first > points[index - 1].date { points[index].startsAfterGap = true }
                next.removeFirst()
            }
        }
        self.points = points
        low = used.map(\.value).min()
        high = used.map(\.value).max()
        average = used.isEmpty ? nil : used.map(\.value).reduce(0, +) / Double(used.count)
        self.readings = used.count
    }

    /// Largest-Triangle-Three-Buckets. It keeps the ends and the peaks that make the shape.
    static func thin(_ data: [(date: Date, value: Double)], to limit: Int) -> [(date: Date, value: Double)] {
        guard data.count > limit, limit >= 3 else { return data }
        var kept = [data[0]], last = 0
        let size = Double(data.count - 2) / Double(limit - 2)
        for bucket in 0..<(limit - 2) {
            let from = Int(Double(bucket) * size) + 1, to = Int(Double(bucket + 1) * size) + 1
            let after = data[to..<min(Int(Double(bucket + 2) * size) + 1, data.count)]
            let ax = after.map { $0.date.timeIntervalSinceReferenceDate }.reduce(0, +) / Double(after.count)
            let ay = after.map(\.value).reduce(0, +) / Double(after.count)
            let x = data[last].date.timeIntervalSinceReferenceDate, y = data[last].value
            var best = from, area = -1.0
            for index in from..<max(to, from + 1) {
                let px = data[index].date.timeIntervalSinceReferenceDate
                let size = abs((x - ax) * (data[index].value - y) - (x - px) * (ay - y))
                if size > area { (area, best) = (size, index) }
            }
            kept.append(data[best])
            last = best
        }
        return kept + [data[data.count - 1]]
    }

    /// The point closest to a finger, found by halving, so scrubbing costs the same at any length.
    func nearest(to date: Date) -> Point? {
        guard !points.isEmpty else { return nil }
        var low = 0, high = points.count
        while low < high {
            let middle = (low + high) / 2
            if points[middle].date < date { low = middle + 1 } else { high = middle }
        }
        let after = min(low, points.count - 1), before = max(0, low - 1)
        return abs(points[before].date.timeIntervalSince(date)) <= abs(points[after].date.timeIntervalSince(date)) ? points[before] : points[after]
    }
}
