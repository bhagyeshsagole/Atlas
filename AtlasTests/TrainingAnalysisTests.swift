import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite("F-242…F-263 analysis facts", .serialized)
struct TrainingAnalysisTests {
    private let account = UUID()
    private let calendar = Calendar.current
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 15))! }

    private func analysis(_ server: StubServer, recovery: RecoveryTrend = .init(), allowed: Bool = true) -> TrainingAnalysis {
        let client = server.client()
        return TrainingAnalysis(progress: ProgressViewModel(supabase: client), account: account,
                                nutrition: NutritionService(supabase: client, health: nil), weightUnit: "lb", distanceUnit: "mi",
                                recovery: { _ in recovery }, mayUseHealth: allowed, now: now, calendar: calendar)
    }

    private func meal(_ daysAgo: Int, calories: Int, protein: Int) -> String {
        let date = calendar.date(byAdding: .day, value: -daysAgo, to: now)!.addingTimeInterval(-3_600).formatted(.iso8601)
        return #"{"id":"\#(UUID())","user_id":"\#(account)","meal_type":"lunch","description":"Secret stew","calories":\#(calories),"protein_g":\#(protein),"logged_at":"\#(date)"}"#
    }

    @Test("Each scope ends tonight")
    func scopes() {
        let server = StubServer()
        defer { server.close() }
        let analysis = analysis(server)
        let tomorrow = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24))!
        #expect(TrainingAnalysis.Scope.allCases.map { analysis.days(in: $0).end } == [tomorrow, tomorrow, tomorrow])
        #expect(analysis.days(in: .week).start == calendar.date(from: DateComponents(year: 2026, month: 12, day: 17)))
        #expect(analysis.days(in: .month).start == calendar.date(from: DateComponents(year: 2026, month: 11, day: 24)))
    }

    @Test("Food covers the whole period without naming a meal")
    func food() async throws {
        let server = StubServer()
        defer { server.close() }
        server.signIn(account)
        let rows = "[\(meal(0, calories: 900, protein: 40)),\(meal(2, calories: 2_100, protein: 160))]"
        server.on("/rest/v1/food_logs") { _ in .json(200, rows) }
        let facts = try await analysis(server).facts(about: .nutrition, in: .week).joined(separator: "\n")
        #expect(facts.contains("Days with meals logged: 2 of 7") && facts.contains("1500 kcal, 100 g protein"))
        #expect(facts.contains("not finished") && !facts.contains("stew"))
    }

    @Test("A failed read throws, and an empty period says there is no data")
    func missing() async throws {
        let server = StubServer()
        defer { server.close() }
        server.signIn(account)
        server.on("/rest/v1/food_logs") { _ in .json(200, "[]") }
        for topic in TrainingAnalysis.Topic.allCases {
            await #expect(throws: TrainingAnalysis.NoData.self) { try await analysis(server).facts(about: topic, in: .month) }
        }
        server.on("/rest/v1/food_logs") { _ in .json(500, "{}") }
        do {
            _ = try await analysis(server).facts(about: .nutrition, in: .month)
            Issue.record("A failed read has to throw")
        } catch { #expect(!(error is TrainingAnalysis.NoData)) }
    }

    @Test("Recovery sends averages of both halves and no single night")
    func rest() async throws {
        let server = StubServer()
        defer { server.close() }
        func ago(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now))! }
        let trend = RecoveryTrend(sleep: [(ago(6), 6), (ago(5), 7), (ago(1), 8)], hrv: [(ago(1), 61)])
        let facts = try await analysis(server, recovery: trend).facts(about: .recovery, in: .week)
        #expect(facts.first == "Sleep: average 7.0 hours from 3 days, first half 6.5 hours, second half 8.0 hours")
        await #expect(throws: TrainingAnalysis.HealthNotAllowed.self) { try await analysis(server, recovery: trend, allowed: false).facts(about: .recovery, in: .week) }
        #expect(facts.contains("Heart rate variability: average 61 ms from 1 days") && !facts.contains { $0.hasPrefix("Resting") })
    }

    @Test("Seven daily bars, with a gap where a day has no value")
    func chart() async throws {
        let server = StubServer()
        defer { server.close() }
        server.signIn(account)
        let rows = "[\(meal(1, calories: 1_800, protein: 120))]"
        server.on("/rest/v1/food_logs") { _ in .json(200, rows) }
        #expect(try await analysis(server).chart(for: .nutrition).map(\.value) == [nil, nil, nil, nil, nil, 1_800, nil])
        #expect(try await analysis(server).chart(for: .lifting).count == 8)
        #expect(try await analysis(server).chart(for: .lifting).last.map { calendar.isDate($0.start, inSameDayAs: calendar.mondayWeek(of: now)!.start) } == true)
    }
}
