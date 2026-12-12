import XCTest
@testable import TruckRoute

final class SavedLoadTests: XCTestCase {
    /// New York, so the daylight-saving tests have a change to cross.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testCapturingKeepsTimesOfDayAndDropsTheDate() {
        let saved = SavedLoad()
        saved.capture(LoadDraft(
            reference: "Dairy",
            pickupDate: date(2026, 12, 8, 7, 30),
            pickupWindowEnd: date(2026, 12, 8, 9),
            deliveryDate: date(2026, 12, 9, 15),
            serviceDurationMinutes: 45,
            notes: "Dock 4",
            rate: 900,
            extraCost: 25
        ), calendar: calendar)

        XCTAssertEqual(saved.pickupMinute, 7 * 60 + 30)
        XCTAssertEqual(saved.pickupWindowEndMinute, 9 * 60)
        XCTAssertEqual(saved.deliveryDeadlineMinute, 1440 + 15 * 60, "next day counts from the pickup day")
        XCTAssertNil(saved.deliveryWindowStartMinute)
        XCTAssertEqual(saved.reference, "Dairy")
        XCTAssertEqual(saved.serviceDurationMinutes, 45)
        XCTAssertEqual(saved.rate, 900)
        XCTAssertEqual(saved.extraCost, 25)
        XCTAssertEqual(saved.notes, "Dock 4")
    }

    func testADraftLandsOnTheChosenDay() {
        let saved = SavedLoad(
            pickupMinute: 7 * 60 + 30,
            deliveryDeadlineMinute: 1440 + 15 * 60,
            deliveryWindowStartMinute: 1440 + 8 * 60,
            deliveryWindowEndMinute: 1440 + 12 * 60,
            rate: 900
        )
        let draft = saved.draft(on: date(2026, 12, 14, 18), calendar: calendar)

        XCTAssertEqual(draft.pickupDate, date(2026, 12, 14, 7, 30))
        XCTAssertEqual(draft.deliveryWindowStart, date(2026, 12, 15, 8))
        XCTAssertEqual(draft.deliveryWindowEnd, date(2026, 12, 15, 12))
        XCTAssertEqual(draft.deliveryDate, date(2026, 12, 15, 15))
        XCTAssertNil(draft.pickupWindowEnd)
        XCTAssertEqual(draft.rate, 900)
        XCTAssertNil(draft.scheduleError)
    }

    func testARoundTripGivesBackTheSameLoadOnAnotherDay() {
        let original = LoadDraft(
            pickupDate: date(2026, 12, 8, 22),
            pickupWindowEnd: date(2026, 12, 9, 1),
            deliveryDate: date(2026, 12, 10, 6),
            deliveryWindowStart: date(2026, 12, 9, 20),
            deliveryWindowEnd: date(2026, 12, 10, 4)
        )
        let saved = SavedLoad()
        saved.capture(original, calendar: calendar)
        let again = saved.draft(on: date(2026, 12, 8), calendar: calendar)

        XCTAssertEqual(again.pickupDate, original.pickupDate)
        XCTAssertEqual(again.pickupWindowEnd, original.pickupWindowEnd)
        XCTAssertEqual(again.deliveryDate, original.deliveryDate)
        XCTAssertEqual(again.deliveryWindowStart, original.deliveryWindowStart)
        XCTAssertEqual(again.deliveryWindowEnd, original.deliveryWindowEnd)
    }

    /// The paperwork says 07:00 whatever the clocks did overnight; a stored
    /// offset in seconds would have put this an hour off.
    func testTimesStayOnTheClockAcrossADaylightSavingChange() {
        // Clocks go back at 02:00 on 1 November 2026 in New York.
        let saved = SavedLoad(pickupMinute: 20 * 60, deliveryDeadlineMinute: 1440 + 7 * 60)
        let draft = saved.draft(on: date(2026, 10, 31), calendar: calendar)

        XCTAssertEqual(draft.pickupDate, date(2026, 10, 31, 20))
        XCTAssertEqual(draft.deliveryDate, date(2026, 11, 1, 7))
    }

    func testSecondsAreDroppedWhenCapturing() {
        let saved = SavedLoad()
        saved.capture(LoadDraft(pickupDate: date(2026, 12, 8, 7, 30).addingTimeInterval(42)), calendar: calendar)
        XCTAssertEqual(saved.pickupMinute, 7 * 60 + 30)
    }

    func testTheNextPickupDayIsTodayUntilPickupOpens() {
        let saved = SavedLoad(pickupMinute: 9 * 60)
        XCTAssertEqual(saved.nextPickupDay(after: date(2026, 12, 8, 8), calendar: calendar), date(2026, 12, 8))
        XCTAssertEqual(saved.nextPickupDay(after: date(2026, 12, 8, 9), calendar: calendar), date(2026, 12, 9))
    }

    func testAContradictorySavedScheduleIsCaught() {
        let saved = SavedLoad(pickupMinute: 10 * 60, deliveryDeadlineMinute: 9 * 60)
        XCTAssertEqual(saved.draft(on: date(2026, 12, 8), calendar: calendar).scheduleError,
                       "Delivery deadline is before pickup.")
    }

    func testTimeText() {
        var calendar = self.calendar
        calendar.locale = Locale(identifier: "en_US_POSIX")
        XCTAssertTrue(SavedLoad.timeText(1440 + 15 * 60, calendar: calendar).hasSuffix("next day"))
        XCTAssertTrue(SavedLoad.timeText(2 * 1440 + 60, calendar: calendar).hasSuffix("in 2 days"))
        XCTAssertFalse(SavedLoad.timeText(7 * 60, calendar: calendar).contains("day"))
    }

    func testALoadRoundTripsThroughItsDraft() {
        let load = Load(reference: "A", pickupDate: date(2026, 12, 8, 7), deliveryDate: date(2026, 12, 8, 17), notes: "n", rate: 500)
        let copy = Load(load.draft)
        XCTAssertEqual(copy.reference, "A")
        XCTAssertEqual(copy.pickupDate, load.pickupDate)
        XCTAssertEqual(copy.deliveryDate, load.deliveryDate)
        XCTAssertEqual(copy.notes, "n")
        XCTAssertEqual(copy.rate, 500)
        XCTAssertFalse(copy.isDelivered)
    }
}
