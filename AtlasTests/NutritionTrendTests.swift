import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite("F-236…F-243 nutrition trends and meals", .serialized)
struct NutritionTrendTests {
    private let calendar = Calendar.current
    private let account = UUID()
    /// Wednesday, December 23 at 15:30 in the time zone of the device.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 15, minute: 30))! }

    private func day(_ day: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day))! }

    private func trend(_ length: TrainingPeriod.Length, _ meals: [Date: [FoodLog]]) -> NutritionTrend {
        NutritionTrend(period: TrainingPeriod(length: length, anchor: now), meals: meals)
    }

    // MARK: Trends

    @Test("Averages and bars count the days with calories")
    func averages() throws {
        let trend = trend(.week, [day(21): [.fixture(calories: 1_000, proteinG: 50), .fixture(calories: 1_000, proteinG: 70)],
                                  day(22): [.fixture(calories: 3_000, proteinG: 100)],
                                  day(23): [.fixture(calories: nil, proteinG: nil)]])
        #expect(trend.logged.map(\.day) == [day(21), day(22)])
        #expect(trend.average(\.calories) == 2_500)
        #expect(trend.average(\.totalProteinG) == 110)
        #expect(trend.bars(\.calories, now: now).map(\.total) == [2_000, 3_000, 0, 0, 0, 0, 0])
        #expect(trend.bars(\.calories, now: now)[2].perDay == nil)
        #expect(self.trend(.week, [:]).average(\.calories) == nil, "No meals is not an average of zero")
        let month = self.trend(.month, [day(21): [.fixture(calories: 900)], day(22): [.fixture(calories: 2_000)], day(24): [.fixture(calories: 3_000)]])
        let blocks = month.bars(\.calories, now: now)
        #expect(blocks.map(\.total) == [0, 0, 900, 5_000, 0], "Blocks begin on the 1st, 8th, 15th, 22nd and 29th")
        #expect(blocks[3].perDay == 2_500)
    }

    @Test("The largest sources come first and the rest are counted")
    func sources() {
        let summary = DailyNutritionSummary([10, 40, nil, 0, 20, 30, 5].map { .fixture(proteinG: $0) })
        let found = summary.sources(of: \.protein_g)
        #expect(found.meals.map(\.amount) == [40, 30, 20, 10] && found.others == 1)
    }

    @Test("A year is one request, and a failed one throws")
    func load() async throws {
        let server = StubServer()
        defer { server.close() }
        server.signIn(account)
        server.on("/rest/v1/food_logs") { [account] _ in
            .json(200, #"[{"id":"\#(UUID())","user_id":"\#(account)","meal_type":"lunch","description":"Rice","calories":400,"logged_at":"2026-03-05T18:00:00Z"}]"#)
        }
        let service = NutritionService(supabase: server.client(), health: nil)
        let year = TrainingPeriod(length: .year, anchor: now)
        let trend = try await NutritionTrend.load(year, for: account, from: service, now: now)
        #expect(trend.logged.map(\.summary.totalCalories) == [400])
        #expect(server.calls(to: "/rest/v1/food_logs").count == 1)
        server.on("/rest/v1/food_logs") { _ in .json(500, "{}") }
        await #expect(throws: (any Error).self) { try await NutritionTrend.load(year, for: account, from: service, now: now) }
    }

    // MARK: Meals

    private func estimate(_ items: [NutritionEstimateItem]) -> NutritionEstimate {
        NutritionEstimate(calories: 900, protein_g: 60, carbs_g: 90, fat_g: 30, fiber_g: 9, sugar_g: 4, sodium_mg: 700,
                          saturated_fat_g: 6, brief_note: "Add greens", items: items)
    }

    @Test("Every food is saved in one request, and a retry sends the same IDs")
    func retry() async throws {
        let server = StubServer()
        defer { server.close() }
        server.signIn(account)
        server.on("/rest/v1/food_logs") { $0.method == "POST" ? .failure(.networkConnectionLost) : .json(200, "[]") }
        let service = NutritionService(supabase: server.client(), health: nil)
        var draft = MealDraft(mealType: "lunch")
        draft.apply(estimate([.fixture(name: "Rice"), .fixture(name: "Salmon"), .fixture(name: "Broccoli")]))
        await #expect(throws: (any Error).self) { try await service.log(draft, for: account) }
        server.on("/rest/v1/food_logs") { $0.method == "POST" ? .json(201, "") : .json(200, "[]") }
        try await service.log(draft, for: account)
        let writes = server.calls(to: "/rest/v1/food_logs").filter { $0.method == "POST" }.map(\.rows)
        let ids = writes.map { $0.compactMap { $0["id"] as? String } }
        #expect(ids.count >= 2 && Set(ids).count == 1 && Set(ids[0]).count == 3)
        #expect(writes.last?.compactMap { $0["description"] as? String } == ["Rice", "Salmon", "Broccoli"])
        #expect(writes.last?.allSatisfy { $0["user_id"] as? String == account.atlasId && $0["meal_type"] as? String == "lunch" } == true)
    }

    @Test("An amount scales from the estimate, also after passing zero")
    func grams() throws {
        var draft = MealDraft()
        draft.apply(estimate([.fixture(grams: 100, calories: 200, proteinG: 30), .fixture(grams: 50, calories: 100, proteinG: 5)]))
        let first = try #require(draft.foods.first)
        draft.setGrams(0, of: first.id)
        #expect(draft.total.calories == 100)
        draft.setGrams(150, of: first.id)
        #expect(draft.total.calories == 400 && draft.total.proteinG == 50)
        draft.setGrams(.nan, of: first.id)
        draft.setGrams(-1, of: first.id)
        #expect(draft.total.calories == 400)
        draft.remove(first.id)
        #expect(draft.entries.count == 1)
    }

    @Test("A meal without foods is one entry with what was typed")
    func single() {
        var draft = MealDraft(mealType: "dinner")
        #expect(!draft.canSave && draft.entries.isEmpty)
        draft.text = "  Pasta  "
        #expect(draft.canSave && draft.needsEstimate && draft.entries.map(\.name) == ["Pasta"])
        draft.apply(estimate([]))
        #expect(!draft.needsEstimate && draft.total.calories == 900 && draft.note == "Add greens")
        #expect(draft.entries.map(\.id) == draft.entries.map(\.id))
        draft.removeEstimate()
        #expect(draft.macros.isEmpty && draft.note.isEmpty)
    }

    @Test("A meal for an earlier day gets the current time on that day")
    func date() {
        #expect(MealDraft().date(now: now) == now)
        #expect(MealDraft(day: day(23)).date(now: now) == now)
        #expect(MealDraft(day: day(20)).date(now: now) == calendar.date(bySettingHour: 15, minute: 30, second: 0, of: day(20)))
    }

    @Test("After the last AI request of the day, an estimate says to come back tomorrow", arguments: [(#"{"code":"daily_limit"}"#, true), ("{}", false)])
    func dailyLimit(_ answer: String, _ isLimit: Bool) async throws {
        let server = StubServer(), address = try #require(URL(string: "https://example.invalid"))
        defer { server.close() }
        let assistant = ClaudeProxyClient(endpointURL: address, anonKey: "", accessTokenProvider: { "token" }, transport: { _ in
            (Data(answer.utf8), try #require(HTTPURLResponse(url: address, statusCode: 429, httpVersion: nil, headerFields: nil)))
        })
        let service = NutritionService(supabase: server.client(), health: nil, claudeProxy: assistant)
        #expect(await service.estimateNutrition(description: "Rice") == nil)
        #expect(try #require(service.lastEstimateError).contains("tomorrow") == isLimit)
    }
}
