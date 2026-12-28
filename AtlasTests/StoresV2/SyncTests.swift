import Foundation
import Testing
@testable import Atlas

@MainActor
struct SyncTests {
    @Test func savesWithoutAConnectionAndSendsLater() async {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.fail(with: .offline)
        stores.fuel.log(.water, amount: 500)
        await stores.sync.settle()
        #expect(stores.sync.waiting == 1)
        #expect(stores.sync.isOffline)
        #expect(await rig.backend.count("intake_logs") == 0)

        // The app was closed in between.
        let reopened = rig.stores()
        await rig.backend.fail(with: nil)
        reopened.sync.resume()
        await reopened.sync.settle()
        #expect(reopened.sync.waiting == 0)
        #expect(!reopened.sync.isOffline)
        #expect(await rig.backend.count("intake_logs") == 1)
    }

    @Test func keepsOnlyTheNewestCopyOfARow() async {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.fail(with: .offline)
        for kg in [80.0, 81, 82] { stores.fuel.logWeight(kg: kg) }
        await stores.sync.settle()
        #expect(stores.sync.waiting == 1)
        await rig.backend.fail(with: nil)
        stores.sync.resume()
        await stores.sync.settle()
        #expect(await rig.backend.writes.count == 1)
        let row = try? RowCoder.read(Tables.WeightRow.self, await rig.backend.writes[0].json)
        #expect(row?.kg == 82)
    }

    @Test func aRefusedRowDoesNotStopTheOthers() async throws {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.fail(with: .notAllowed)
        stores.fuel.log(.water, amount: 250)
        await stores.sync.settle()
        #expect(stores.sync.refused.map(\.table) == ["intake_logs"])
        await rig.backend.fail(with: nil)
        stores.fuel.log(.caffeine, amount: 95)
        await stores.sync.settle()
        #expect(await rig.backend.count("intake_logs") == 1)
        let refused = try #require(stores.sync.refused.first)
        stores.sync.retry(refused.id)
        await stores.sync.settle()
        #expect(await rig.backend.count("intake_logs") == 2)
        #expect(stores.sync.refused.isEmpty)
    }

    @Test func anAthleteCanDropARefusedRow() async throws {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.fail(with: .notAllowed)
        stores.fuel.log(.water, amount: 250)
        await stores.sync.settle()
        await rig.backend.fail(with: .offline)
        stores.fuel.log(.caffeine, amount: 95)
        await stores.sync.settle()
        #expect(stores.sync.waiting == 2)
        let refused = try #require(stores.sync.refused.first)
        stores.sync.discard(refused.id)
        await stores.sync.settle()
        #expect(stores.sync.refused.isEmpty)
        #expect(stores.sync.waiting == 1)
        await rig.backend.fail(with: nil)
        stores.sync.resume()
        await stores.sync.settle()
        #expect(await rig.backend.count("intake_logs") == 1)
    }

    @Test func waitsForATableThatIsMissing() async {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.hide(["intake_logs"])
        stores.fuel.log(.water, amount: 250)
        stores.fuel.logWeight(kg: 80)
        await stores.sync.settle()
        #expect(stores.sync.isWaitingForServer)
        #expect(stores.sync.waiting == 1)
        #expect(await rig.backend.count("body_weights") == 1)
        await rig.backend.hide([])
        stores.sync.resume()
        await stores.sync.settle()
        #expect(stores.sync.waiting == 0)
    }

    @Test func nothingIsSentAfterSignOut() async {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.fail(with: .offline)
        stores.fuel.log(.water, amount: 250)
        await stores.sync.settle()
        stores.close()
        await rig.backend.fail(with: nil)
        stores.sync.resume()
        await stores.sync.settle()
        #expect(await rig.backend.count("intake_logs") == 0)
        // Another account on this phone doesn't see it or send it.
        let other = rig.stores(account: friend)
        other.sync.resume()
        await other.sync.settle()
        #expect(other.sync.waiting == 0)
        #expect(await rig.backend.count("intake_logs") == 0)
    }

    @Test func aDamagedQueueFileIsSetAside() async throws {
        let rig = Rig()
        let folder = rig.directory.appending(path: "AtlasPendingWrites")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.appending(path: me.uuidString + ".json"))
        let stores = rig.stores()
        stores.fuel.log(.water, amount: 250)
        await stores.sync.settle()
        #expect(await rig.backend.count("intake_logs") == 1)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: me.uuidString + ".json.damaged").path))
    }

    /// Reading and sending at the same moment used to take the same entry out twice, which lost the next one or closed the app.
    @Test func savingWhileTheListIsReadLosesNothing() async {
        for _ in 0..<40 {
            let rig = Rig(), sync = SyncStore(account: me, backend: rig.backend, directory: rig.directory)
            for _ in 0..<3 { sync.save(Tables.IntakeRow(id: UUID(), kind: "water", amount: 250, name: nil, loggedAt: noon, editedAt: noon), in: Tables.intake, id: UUID()) }
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<6 { group.addTask { _ = await sync.waitingIDs("intake_logs") } }
            }
            await sync.settle()
            #expect(await rig.backend.count("intake_logs") == 3)
        }
    }

    @Test func deletingAnUnsentRowLeavesNothingBehind() async throws {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.hide(["intake_logs"])
        stores.fuel.log(.water, amount: 250)
        await stores.sync.settle()
        await rig.backend.hide([])
        try await stores.fuel.remove(try #require(stores.fuel.drinks.first))
        stores.sync.resume()
        await stores.sync.settle()
        #expect(await rig.backend.count("intake_logs") == 0)
        #expect(stores.fuel.drinks.isEmpty)
    }

    @Test func erasingAnAccountRemovesItsFilesAndSettings() async {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.fail(with: .offline)
        stores.fuel.log(.water, amount: 250)
        stores.strength.unit = .kg
        stores.strength.save(GymProfile.preset(.home, name: "Garage", unit: .kg))
        await stores.sync.settle()
        AthleteStores.erase(me, directory: rig.directory, defaults: rig.defaults)
        let again = rig.stores()
        #expect(again.strength.unit == .lb)
        #expect(again.strength.gyms.isEmpty)
        again.sync.resume()
        await again.sync.settle()
        #expect(again.sync.waiting == 0)
    }
}

@MainActor
struct RecordTests {
    @Test func aRecordSurvivesARestartWithoutAConnection() async {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.fail(with: .offline)
        let project = ClimbProject(name: "Blue arete", scale: .vScale, grade: "V6", place: .indoor)
        stores.climbing.save(project)
        await stores.sync.settle()
        #expect(rig.stores().climbing.projects.map(\.project) == [project])
    }

    @Test func theNewerEditWinsBetweenTwoDevices() async throws {
        let rig = Rig(), phone = rig.stores()
        var project = ClimbProject(name: "Arete", scale: .vScale, grade: "V6", place: .indoor)
        phone.climbing.save(project)
        await phone.sync.settle()

        // An older edit from another device arrives after the newer one.
        var old = project
        old.name = "Old name"
        let payload = JSONText(data: try RowCoder.encoder.encode(old))
        let stale = AthleteRecords.Row(id: project.id, kind: "climb_project", payload: payload, happenedAt: noon, editedAt: noon.addingTimeInterval(-60))
        try await rig.backend.save(stale, in: AthleteRecords.table)
        await phone.records.refresh()
        #expect(phone.climbing.projects.first?.project.name == "Arete")

        project.name = "New name"
        let newer = AthleteRecords.Row(id: project.id, kind: "climb_project", payload: JSONText(data: try RowCoder.encoder.encode(project)), happenedAt: noon, editedAt: noon.addingTimeInterval(60))
        try await rig.backend.save(newer, in: AthleteRecords.table)
        await phone.records.refresh()
        #expect(phone.climbing.projects.first?.project.name == "New name")
    }

    @Test func removingEmptiesTheRecordAndStaysRemoved() async {
        let rig = Rig(), stores = rig.stores()
        let shoe = Shoe(name: "Pegasus", use: .daily)
        stores.endurance.save(shoe)
        stores.endurance.remove(shoe)
        await stores.sync.settle()
        #expect(stores.endurance.shoes.isEmpty)
        await stores.records.refresh()
        #expect(stores.endurance.shoes.isEmpty)
        #expect(await rig.backend.value("athlete_records", "payload", where: shoe.id) == "{\n}")
    }

    @Test func anUnknownKindIsKept() async throws {
        let rig = Rig(), stores = rig.stores()
        let row = AthleteRecords.Row(id: UUID(), kind: "from_the_future", payload: JSONText(data: Data(#"{"a":[1,2.5,null,true]}"#.utf8)), happenedAt: noon, editedAt: noon)
        try await rig.backend.save(row, in: AthleteRecords.table)
        await stores.records.refresh()
        #expect(stores.records.status == .ready)
        #expect(await rig.backend.count("athlete_records") == 1)
        #expect(String(decoding: try RowCoder.encoder.encode(row.payload), as: UTF8.self) == #"{"a":[1,2.5,null,true]}"#)
    }

    @Test func theClockGoingBackDoesNotLoseAnEdit() async {
        let rig = Rig(), stores = rig.stores()
        var shoe = Shoe(name: "First", use: .daily)
        stores.endurance.save(shoe)
        rig.clock.move(-3_600)
        shoe.name = "Second"
        stores.endurance.save(shoe)
        await stores.sync.settle()
        await stores.records.refresh()
        #expect(stores.endurance.shoes.first?.name == "Second")
    }

    @Test func twoDevicesEditOnePlanForARace() {
        let race = UUID()
        #expect(EnduranceStore.linked(race, "budget") == EnduranceStore.linked(race, "budget"))
        #expect(EnduranceStore.linked(race, "budget") != EnduranceStore.linked(race, "fuel"))
        #expect(EnduranceStore.linked(race, "budget") != EnduranceStore.linked(UUID(), "budget"))
    }

    @Test func daysKeepTheirDateAcrossTimeZones() {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let day = DayStamp(at(2026, 3, 8, 23), calendar: chicago)
        #expect(day.text == "2026-03-08")
        #expect(day.date(calendar: tokyo).map { DayStamp($0, calendar: tokyo) } == day)
    }
}
