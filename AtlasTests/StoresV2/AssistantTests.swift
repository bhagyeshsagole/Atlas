import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite struct AssistantTests {
    @Test func `The server gets the hash of a key, and the key is shown once`() async throws {
        let rig = Rig(), store = rig.stores().assistants
        await store.load()
        guard case .empty = store.keys else { Issue.record("\(store.keys)"); return }
        await store.makeKey(for: "  Claude ", sharesHealth: false)
        let fresh = try #require(store.fresh)
        #expect(fresh.name == "Claude" && fresh.secret.wholeMatch(of: /atlas_[A-Za-z0-9_-]{43}/) != nil)

        let write = try #require(await rig.backend.writes.last), sent = String(decoding: write.json, as: UTF8.self)
        #expect(write.kind == .insert(on: nil) && write.table == "assistant_keys")
        #expect(sent.contains(AssistantStore.hash(fresh.secret)) && !sent.contains(fresh.secret))
        #expect(try JSONSerialization.jsonObject(with: write.json) as? [String: AnyHashable] == ["id": fresh.id.uuidString, "name": "Claude", "key_hash": AssistantStore.hash(fresh.secret), "shares_health": false])
        store.forgetSecret()
        #expect(store.fresh == nil)
    }

    @Test func `The hash is the one the server works out, and no two keys are the same`() {
        #expect(AssistantStore.hash("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(Set((0..<200).map { _ in AssistantStore.newSecret() }).count == 200)
    }

    private func seed(_ backend: MemoryBackend, _ names: [String], used: Date? = nil) async {
        await backend.seed("assistant_keys", names.map { AssistantStore.Key(id: UUID(), name: $0, sharesHealth: false, createdAt: noon.days(-200), lastUsedAt: used) }, adding: ["user_id": me.uuidString])
    }

    @Test func `Body data and removal go to one key only`() async throws {
        let rig = Rig()
        await seed(rig.backend, ["Claude", "Other"], used: noon)
        let store = rig.stores().assistants
        await store.load()
        let key = try #require(store.keys.value?.first { $0.name == "Claude" })
        await store.share(health: true, with: key)
        let change = try #require(await rig.backend.writes.last)
        #expect(change.kind == .update && change.filters == [.equals("id", key.id)] && String(decoding: change.json, as: UTF8.self) == #"{"shares_health":"true"}"#)
        await store.remove(key)
        #expect(store.keys.value?.map(\.name) == ["Other"] && store.problem == nil)
    }

    @Test func `Five keys are the limit, and an unused one says so`() async {
        let rig = Rig()
        await seed(rig.backend, ["1", "2", "3", "4", "5"])
        let store = rig.stores().assistants
        #expect(store.canAdd)
        await store.load()
        #expect(!store.canAdd && store.keys.value?.allSatisfy(store.isExpired) == true)
        #expect(!store.isExpired(.init(id: UUID(), name: "x", sharesHealth: false, createdAt: noon.days(-200), lastUsedAt: noon.days(-3))))
    }

    @Test func `A failed change makes no key and keeps the list`() async {
        let rig = Rig()
        await seed(rig.backend, ["Claude"], used: noon)
        let store = rig.stores().assistants
        await store.load()
        await rig.backend.fail(with: .offline)
        await store.makeKey(for: "New", sharesHealth: true)
        #expect(store.fresh == nil && store.problem == .offline && store.keys.value?.count == 1)
        await rig.backend.fail(with: nil)
        await rig.backend.hide(["assistant_keys"])
        await store.load()
        guard case .failed(.notDeployed) = store.keys else { Issue.record("\(store.keys)"); return }
    }
}

/// What comes straight from WHOOP goes to Ask only after a yes of its own.
@MainActor
@Suite struct AskWithoutStrapTests {
    private func strap(_ backend: MemoryBackend) async {
        await backend.seed("wearable_days", (0..<20).map {
            Tables.WearableDayRow(provider: "whoop", day: DayStamp(noon.days(-$0), calendar: chicago), hrvRmssdMs: 71, restingHeartRate: 48, recoveryScore: 64, sleepHours: 7.4, respiratoryRate: 14, isCalibrating: false, strain: 11.5)
        })
    }

    private func numbers(_ stores: AthleteStores) -> Set<Double> {
        Set([AskMetric.hrv, .restingPulse, .sleep, .breathing].flatMap { stores.ask.data().series[$0]?.days.values.map { $0 } ?? [] })
    }

    private func loaded(_ rig: Rig, _ health: MemoryHealth = MemoryHealth()) async -> AthleteStores {
        let stores = rig.stores(health)
        await stores.refresh()
        stores.ask.allow(asking: true)
        stores.ask.allow(health: true)
        return stores
    }

    @Test func `Readings straight from WHOOP go to Ask only after a separate yes, and stop at once`() async {
        let rig = Rig()
        await strap(rig.backend)
        await rig.backend.seed("wearable_connections", [Tables.ConnectionRow(provider: "whoop", status: "connected", connectedAt: noon, lastSyncAt: noon)])
        let stores = await loaded(rig)
        await stores.wearable.load()
        #expect(stores.recovery.readsStrap && stores.recovery.vitals[.hrvRMSSD]?.days.isEmpty == false)
        #expect(numbers(stores).isEmpty && stores.ask.data().series[.strain] == nil)

        await rig.backend.answer("whoop-connect") { _ in Data(#"{"status":"saved"}"#.utf8) }
        #expect(await stores.allow(.ask, true))
        #expect(numbers(stores) == [71, 48, 7.4, 14] && stores.ask.data().series[.strapRecovery]?.days.values.first == 64 && stores.ask.data().series[.strain]?.days.count == 20)
        // Without sleep and body data for Ask nothing of it goes either.
        stores.ask.allow(health: false)
        #expect(numbers(stores).isEmpty && stores.ask.data().series[.strain] == nil)
        stores.ask.allow(health: true)

        // Taken back without a connection. It counts here at once, and the server hears it later.
        await rig.backend.fail(with: .offline)
        #expect(await !stores.allow(.ask, false))
        #expect(numbers(stores).isEmpty && stores.wearable.unsent == [.ask])
        await rig.backend.fail(with: nil)
        await stores.wearable.load()
        #expect(stores.wearable.unsent.isEmpty && !stores.wearable.uses.contains(.ask))
    }

    @Test func `The watch answers in its place, and a typed night still counts`() async {
        let rig = Rig()
        await strap(rig.backend)
        let day = { chicago.startOfDay(for: noon.days(-$0)) }
        let watch = (0..<20).flatMap { [Reading(vital: .restingHeartRate, source: .appleWatch, day: day($0), value: 55), Reading(vital: .sleepHours, source: .appleWatch, day: day($0), value: 6.5)] }
        let stores = await loaded(rig, MemoryHealth(readings: watch))
        stores.recovery.saveNight(hours: 9, on: noon.days(-2))
        #expect(numbers(stores) == [55, 6.5, 9])
        #expect(stores.ask.data().series[.sleep]?.days[day(2)] == 9)
    }

    @Test func `What the WHOOP app writes to Apple Health belongs to the person`() async {
        let rig = Rig()
        let stores = await loaded(rig, MemoryHealth(readings: (0..<20).map { Reading(vital: .sleepHours, source: .whoop, day: chicago.startOfDay(for: noon.days(-$0)), value: 7) }))
        #expect(!stores.recovery.readsStrap && numbers(stores) == [7])
    }
}
