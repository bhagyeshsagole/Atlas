import Foundation
import Testing
@testable import Atlas

/// Times on this Mac with the large account. A phone is slower, so these limits only catch a step backwards. The numbers go to the log.
@MainActor
@Suite("Speed with three years of data", .serialized)
struct SpeedTests {
    /// The middle of several runs, in milliseconds.
    private func time(_ name: String, runs: Int = 5, _ work: () async throws -> Void) async rethrows -> Double {
        var all: [Double] = []
        for _ in 0..<runs {
            let start = ContinuousClock.now
            try await work()
            all.append((ContinuousClock.now - start) / .milliseconds(1))
        }
        let middle = all.sorted()[all.count / 2]
        print("SPEED \(name): \(middle.formatted(.number.precision(.fractionLength(1)))) ms")
        return middle
    }

    @Test func `The large account is as large as promised`() {
        let rows = LargeAccount.rows(), health = LargeAccount.health()
        #expect(rows.workouts.count == 900 && rows.sets.count >= 15_000 && health.nights.count == 1_000 && LargeAccount.meals().count == 3_000)
        #expect(Set(rows.sets.map(\.id)).count == rows.sets.count && Set(rows.workouts.map(\.id)).count == 900)
    }

    @Test func `Training of three years opens from the phone`() async throws {
        let (_, open) = await LargeAccount.stores()
        let build = LargeAccount.rows()
        let work = await time("work out the training log") { _ = History(build) }
        let training = await time("open the training log from the phone", runs: 3) {
            let stores = open()
            await stores.history.load()
            try? #require(stores.history.current.workouts.count == 900)
        }
        _ = await time("set up the stores with today's shape", runs: 3) { _ = open() }
        let ready = open()
        await ready.history.load()
        let marks = await time("work out the muscle marks") { _ = ready.strength.marks }
        _ = await time("find a ranking") { _ = ready.strength.recentBest(.bench) }
        let food = await time("open food from the phone", runs: 1) {
            await ready.fuel.load()
            try? #require(!ready.fuel.meals.isEmpty)
        }
        #expect(work < 2_000 && training < 6_000 && food < 1_500 && marks < 500)
    }

    @Test func `One tap doesn't wait for the training log`() async {
        let (stores, _) = await LargeAccount.stores()
        await stores.fuel.load()
        await stores.history.load()
        let water = await time("log water until the store has it") { stores.fuel.log(.water, amount: 250) }
        let actions = await time("suggestions for the panel") { _ = stores.today.quickActions() }
        let timeline = await time("the timeline of a day") { _ = stores.today.timeline(on: PreviewScene.noon) }
        #expect(water < 100 && actions < 100 && timeline < 100)
        await stores.sync.settle()
    }

    @Test func `A month and today are there at once`() async throws {
        let (stores, _) = await LargeAccount.stores(withCalendar: true)
        await stores.refresh()
        await stores.days.settle()
        var slowest = 0.0
        for back in 0..<12 {
            let month = try #require(Calendar.current.date(byAdding: .month, value: -back, to: PreviewScene.noon)), start = ContinuousClock.now
            let found = stores.days.month(month)
            slowest = max(slowest, (ContinuousClock.now - start) / .milliseconds(1))
            #expect(!found.days.isEmpty)
        }
        print("SPEED slowest month of a year: \(slowest.formatted(.number.precision(.fractionLength(1)))) ms")
        let today = await time("work out today again after an entry") { stores.days.refresh() }
        #expect(slowest < 50 && today < 50)

        stores.ask.allow(asking: true)
        stores.ask.allow(health: true)
        await stores.fuel.load()
        // Both run while the chat slides up.
        let chat = await time("open the chat") { _ = (stores.ask.suggestions, stores.ask.usualMeals(3)) }
        #expect(chat < 50 && stores.ask.suggestions.count == 4)
        let read = await time("read everything for a question") { _ = stores.ask.data() }
        var tools = AskTools(stores.ask.data())
        let why = await time("look for what changed") { _ = tools.run("explain_change", .object(["metric": .string("sleep_hours"), "from": .string("2026-12-08"), "to": .string("2026-12-14")])) }
        #expect(read < 1_000 && why < 1_000)
    }

    @Test func `Where the time of the training log goes`() async throws {
        let rows = LargeAccount.rows()
        let data = try RowCoder.encoder.encode(rows)
        let write = try await time("write the training log as a file", runs: 3) { _ = try RowCoder.encoder.encode(rows) }
        let read = try await time("read the file of the training log", runs: 3) { _ = try RowCoder.decoder.decode(History.Rows.self, from: data) }
        let compare = await time("see that nothing changed") { _ = rows.sameTraining(as: rows) }
        print("SPEED size of the file: \(data.count / 1_000_000) MB")
        #expect(write < 6_000 && read < 6_000 && compare < 500)
    }
}
