import Foundation
import Testing
@testable import Atlas

@Suite("Times of the server") struct TimestampTests {
    private func slow(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }

    @Test func `The quick reader agrees with Apple's for every shape`() throws {
        for text in ["2026-12-14T18:00:00Z", "2026-12-14T18:00:00.123Z", "2026-12-14T18:00:00+00:00", "2026-12-14T18:00:00.5+00:00", "2024-02-29T23:59:59-06:00", "2000-02-29T00:00:00+05:30",
                     "1969-12-31T23:59:59Z", "1900-03-01T00:00:00Z", "2100-02-28T12:00:00Z", "0001-01-01T00:00:00Z"] {
            let mine = try #require(Timestamp.date(text), "\(text)"), apple = try #require(slow(text), "\(text)")
            #expect(abs(mine.timeIntervalSince(apple)) < 0.0005, "\(text)")
        }
        // The server sends microseconds, and none of them are lost.
        #expect(Timestamp.date("2026-12-14T18:00:00.123456+00:00")?.timeIntervalSince(slow("2026-12-14T18:00:00Z")!).formatted(.number.precision(.fractionLength(6))) == 0.123456.formatted(.number.precision(.fractionLength(6))))
    }

    @Test func `What isn't a time stays none`() {
        for text in ["", "today", "2026-12-14", "2026-13-01T00:00:00Z", "2026-11-31T00:00:00Z", "2025-02-29T00:00:00Z", "2026-12-14T25:00:00Z", "2026-12-14T18:00:00.Z", "2026-12-14T18:00:00.123", "2026-12-14T18:00:00Zx"] {
            #expect(Timestamp.date(text) == slow(text), "\(text)")
        }
    }

    @Test func `A time that was written reads back the same, and looks like Apple's`() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<4_000 {
            let date = Date(timeIntervalSince1970: (Double.random(in: -2_000_000_000...4_000_000_000, using: &random) * 1_000).rounded() / 1_000)
            let text = Timestamp.text(date)
            #expect(Timestamp.date(text) == date)
            #expect(slow(text).map { abs($0.timeIntervalSince(date)) < 0.0015 } == true)
        }
        #expect(Timestamp.text(Date(timeIntervalSince1970: 0)) == "1970-01-01T00:00:00.000Z")
        #expect(Timestamp.text(Date(timeIntervalSince1970: -0.001)) == "1969-12-31T23:59:59.999Z")
        #expect(DayStamp(Date(timeIntervalSince1970: 0), calendar: { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt; return calendar }()).text == "1970-01-01")
    }
}

@Suite("One workout from several devices") struct SessionMergeSpeedTests {
    /// The version before, which compared each session with every other one.
    private func plain(_ sessions: [RecordedSession]) -> [RecordedSession] {
        sessions.sorted { ($0.start, $0.source == .manual ? 1 : 0) < ($1.start, $1.source == .manual ? 1 : 0) }.reduce(into: []) { merged, next in
            func same(_ a: RecordedSession, _ b: RecordedSession) -> Bool {
                guard a.type == b.type || a.type == "other" || b.type == "other" else { return false }
                let shared = min(a.end, b.end).timeIntervalSince(max(a.start, b.start)), shorter = min(a.end.timeIntervalSince(a.start), b.end.timeIntervalSince(b.start))
                return shorter > 0 ? shared / shorter > 0.5 : abs(a.start.timeIntervalSince(b.start)) <= 90
            }
            guard let index = merged.lastIndex(where: { same($0, next) }) else { return merged.append(next) }
            if merged[index].source != .manual, next.source == .manual { merged[index] = next }
        }
    }

    @Test func `Looking only at sessions that are close gives the same answer`() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<60 {
            var sessions: [RecordedSession] = [], start = noon
            for _ in 0..<60 {
                start = start.addingTimeInterval(Double.random(in: 1_800...60_000, using: &random))
                let length = Double.random(in: 600...14_400, using: &random)
                sessions.append(RecordedSession(id: UUID(), type: "run", source: .manual, start: start, end: start.addingTimeInterval(length)))
                // The strap starts a little later or earlier.
                if Bool.random(using: &random) {
                    let shift = Double.random(in: -120...120, using: &random)
                    sessions.append(RecordedSession(id: UUID(), type: "other", source: .whoop, start: start.addingTimeInterval(shift), end: start.addingTimeInterval(length + shift)))
                }
            }
            #expect(SessionMerge.merge(sessions.shuffled()).map(\.session.id) == plain(sessions).map(\.id))
        }
    }
}
