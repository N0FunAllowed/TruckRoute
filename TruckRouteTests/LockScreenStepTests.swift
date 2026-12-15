import SwiftData
import XCTest
@testable import TruckRoute

final class SnapshotAdvanceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func stop(_ kind: TripSnapshot.Stop.Kind, _ name: String, arrived: Date? = nil, opens: Date? = nil) -> TripSnapshot.Stop {
        TripSnapshot.Stop(kind: kind, name: name, address: "", latitude: 0, longitude: 0,
                          opens: opens, arrivedAt: arrived, loadID: kind == .yard ? nil : "load")
    }

    private var snapshot: TripSnapshot {
        TripSnapshot(next: stop(.pickup, "Prairie"), later: [stop(.dropoff, "Badger"), stop(.yard, "Yard")], stopsLeft: 2)
    }

    func testTheButtonFollowsTheStop() {
        XCTAssertEqual(stop(.pickup, "A").nextStep, .arrived)
        XCTAssertEqual(stop(.pickup, "A", arrived: now).nextStep, .loaded)
        XCTAssertEqual(stop(.dropoff, "B", arrived: now).nextStep, .delivered)
        XCTAssertEqual(stop(.yard, "Y").nextStep, .home)
    }

    func testArrivingStartsTheDockClockFromTheAppointment() {
        var trip = snapshot
        trip.next?.opens = now.addingTimeInterval(1800)
        let arrived = trip.advanced(by: .arrived, at: now, freeTime: 7200)
        XCTAssertEqual(arrived.next?.arrivedAt, now)
        XCTAssertEqual(arrived.next?.detentionStartsAt, now.addingTimeInterval(1800 + 7200))
        XCTAssertEqual(arrived.next?.nextStep, .loaded)
        XCTAssertEqual(arrived.stopsLeft, 2)
    }

    func testLoadedMovesOnToTheDropOffUnderWay() {
        let loaded = snapshot.advanced(by: .loaded, at: now, freeTime: 7200)
        XCTAssertEqual(loaded.next?.name, "Badger")
        XCTAssertEqual(loaded.next?.isEnRoute, true)
        XCTAssertEqual(loaded.later.map(\.name), ["Yard"])
        XCTAssertEqual(loaded.stopsLeft, 1)

        let delivered = loaded.advanced(by: .delivered, at: now, freeTime: 7200)
        XCTAssertEqual(delivered.next?.kind, .yard)
        XCTAssertEqual(delivered.next?.isEnRoute, false)
        XCTAssertEqual(delivered.stopsLeft, 0)

        let home = delivered.advanced(by: .home, at: now, freeTime: 7200)
        XCTAssertNil(home.next)
        XCTAssertTrue(home.isFinished)
    }

    func testOldSnapshotsWithoutALoadStillRead() throws {
        let json = #"{"kind":"pickup","name":"A","address":"","latitude":0,"longitude":0,"isLate":false,"isEnRoute":false}"#
        let stop = try JSONDecoder().decode(TripSnapshot.Stop.self, from: Data(json.utf8))
        XCTAssertNil(stop.loadID)
    }
}

@MainActor
final class TripStepRunnerTests: XCTestCase {
    func testALoadIsFoundAgainFromItsKeyAndStepsOnlyOnce() throws {
        let container = try ModelContainer(
            for: Load.self, Place.self, SavedLoad.self, LoadDocument.self, FuelPurchase.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let context = container.mainContext
        let load = Load(reference: "Heartland")
        context.insert(load)
        try context.save()

        let key = try XCTUnwrap(LoadKey.string(for: load))
        let found = try XCTUnwrap(LoadKey.load(key, in: context))
        XCTAssertEqual(found.reference, "Heartland")
        XCTAssertNil(LoadKey.load("not a key", in: context))

        let first = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(TripStepRunner.record(.arrived, at: .pickup, on: found, now: first))
        XCTAssertFalse(TripStepRunner.record(.arrived, at: .pickup, on: found, now: first.addingTimeInterval(60)),
                       "a second tap on a stale button keeps the first time")
        XCTAssertEqual(load.arrivedAtPickup, first)
        XCTAssertTrue(TripStepRunner.record(.loaded, at: .pickup, on: found, now: first.addingTimeInterval(3600)))
        XCTAssertTrue(TripStepRunner.record(.delivered, at: .dropoff, on: found, now: first.addingTimeInterval(7200)))
        XCTAssertTrue(load.isDelivered)
        XCTAssertEqual(load.deliveredAt, first.addingTimeInterval(7200))
    }
}
