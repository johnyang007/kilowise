import SwiftUI
import XCTest
@testable import Kilowise

final class ActivityLogTests: XCTestCase {
    private let english = Locale(identifier: "en")
    private let units = UnitsDTO.metricDefaults
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private func day(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 5, day: day, hour: hour))!
    }

    private func drive(
        _ id: Int, _ start: Date?, from: String? = "Home", to: String? = "Office",
        distance: Double? = 10, energy: Double? = 1.5
    ) -> DriveEntry {
        DriveEntry(
            id: id, cacheKey: "\(id)", start: start, end: start, origin: from, destination: to, distance: distance,
            minutes: 20, energy: energy, efficiency: nil, startLevel: nil, endLevel: nil, outsideTemperature: nil
        )
    }

    private func charge(
        _ id: Int, _ start: Date? = nil, address: String? = "Home", added: Double? = 20, used: Double? = 22,
        cost: Double? = nil, minutes: Int? = 240, isFast: Bool? = nil
    ) -> ChargeEntry {
        ChargeEntry(
            id: id, cacheKey: "\(id)", start: start, end: start, address: address, energyAdded: added,
            energyUsed: used, cost: cost, minutes: minutes, startLevel: nil, endLevel: nil, coordinate: nil,
            peakPower: nil, isFastCharger: isFast
        )
    }

    func testSectionSwipesRequireClearHorizontalMovementAndStopAtTheEnds() {
        typealias Section = ActivityTabView.Section
        func swipe(_ from: Section, _ x: CGFloat, _ y: CGFloat = 0, rtl: Bool = false) -> Section? {
            segmentAfterSwipe(
                from: from, translation: CGSize(width: x, height: y), layoutDirection: rtl ? .rightToLeft : .leftToRight
            )
        }
        XCTAssertEqual(swipe(.drives, -100, 10), .charges)
        XCTAssertEqual(swipe(.charges, 100), .drives)
        XCTAssertEqual(swipe(.drives, 100, rtl: true), .charges)
        XCTAssertEqual(swipe(.drives, 100), .all)
        XCTAssertNil(swipe(.all, 100))
        XCTAssertNil(swipe(.charges, -100))
        XCTAssertNil(swipe(.drives, -28))
        XCTAssertNil(swipe(.drives, -80, 75))
        XCTAssertNil(swipe(.charges, 60, -200))
    }

    func testBoundedTapAllowsSmallJitterAndRejectsDrags() {
        var tracker = BoundedTapTracker(maximumDistance: 10)
        XCTAssertTrue(tracker.begin(at: CGPoint(x: 100, y: 100)))
        XCTAssertTrue(tracker.move(to: CGPoint(x: 106, y: 108))) // distance == 10
        XCTAssertTrue(tracker.end(at: CGPoint(x: 106, y: 108)))

        // A short horizontal drag inside a card (e.g. -28pt) fails permanently,
        // even if the finger moves back to its starting point before lifting.
        XCTAssertTrue(tracker.begin(at: CGPoint(x: 100, y: 100)))
        XCTAssertFalse(tracker.move(to: CGPoint(x: 72, y: 100)))
        XCTAssertFalse(tracker.move(to: CGPoint(x: 100, y: 100)))
        XCTAssertFalse(tracker.end(at: CGPoint(x: 100, y: 100)))

        // A second touch cancels the tap, and after reset a clean tap works again.
        XCTAssertTrue(tracker.begin(at: CGPoint(x: 50, y: 50)))
        XCTAssertFalse(tracker.begin(at: CGPoint(x: 60, y: 50), activeTouchCount: 2))
        XCTAssertFalse(tracker.end(at: CGPoint(x: 50, y: 50)))

        XCTAssertTrue(tracker.begin(at: CGPoint(x: 50, y: 50)))
        XCTAssertTrue(tracker.end(at: CGPoint(x: 52, y: 51)))
    }

    func testTimelineKeepsKindsDistinctAndSitesGapsOnlyBetweenAdjacentEvents() {
        let timeline = BatteryTimeline(drives: [drive(7, day(1)), drive(8, nil)], charges: [charge(7, day(1, hour: 15))])
        XCTAssertEqual(timeline.entries.map(\.id), ["charge-7", "drive-7", "drive-8"])
        XCTAssertEqual(timeline.days.count, 2)
        XCTAssertEqual(timeline.days.first?.entries.first?.parkedMinutes, 180)
        XCTAssertNil(timeline.days.last?.entries.first?.parkedMinutes)
        XCTAssertNil(timeline.scale.position(nil))
    }

    func testCalendarCountsOnlyDatedEventsAndHonoursFirstWeekday() throws {
        var cal = calendar
        cal.firstWeekday = 2
        let month = ActivityCalendarMonth(containing: day(19), calendar: cal)
        XCTAssertEqual(month.leadingBlanks, 4)
        XCTAssertEqual(month.days.count, 31)
        let entries = BatteryTimeline(drives: [drive(1, day(1)), drive(2, nil)],
                                      charges: [charge(1, day(1, hour: 23)), charge(2, day(32))], calendar: cal)
        XCTAssertEqual(month.rows(in: entries.days).map(\.id), ["charge-1", "drive-1"])
        let leap = try XCTUnwrap(cal.date(from: DateComponents(year: 2024, month: 2, day: 1)))
        XCTAssertEqual(ActivityCalendarMonth(containing: leap, calendar: cal).days.count, 29)
    }

    func testBatteryAxisAddsMarginAndClipsAtPhysicalLimits() {
        let axis = BatteryTimeline.Scale([48, nil, 85])
        XCTAssertEqual(axis.lower, 40)
        XCTAssertEqual(axis.upper, 90)
        XCTAssertEqual(axis.position(65), 0.5)
        XCTAssertNil(axis.position(101))
        XCTAssertEqual(BatteryTimeline.Scale([100]).upper, 100)
        XCTAssertEqual(BatteryTimeline.Scale([0]).lower, 0)
    }

    // MARK: - Filter

    func testTheLastDayOfAPeriodCountsInFull() {
        let entries = [drive(1, day(3, hour: 23)), drive(2, day(4, hour: 0)), drive(3, day(1)), drive(4, nil)]
        var filter = ActivityFilter()
        XCTAssertEqual(filter.drives(entries, units: units, calendar: calendar).count, 4)
        filter.from = day(2); filter.through = day(3)
        XCTAssertEqual(filter.drives(entries, units: units, calendar: calendar).map(\.id), [1])
    }

    func testSearchMatchesEitherEndWithoutCaseOrAccents() {
        let entries = [drive(1, day(1), from: "Café Rouge"), drive(2, day(1), to: "Airport"), drive(3, day(1), from: nil, to: nil)]
        XCTAssertEqual(ActivityFilter(search: " cafe ").drives(entries, units: units).map(\.id), [1])
        XCTAssertEqual(ActivityFilter(search: "AIR").drives(entries, units: units).map(\.id), [2])
        XCTAssertEqual(ActivityFilter(place: "Home").drives(entries, units: units).map(\.id), [2])
    }

    func testDistanceIsComparedInTheUnitsOnScreen() {
        let entries = [drive(1, day(1), distance: 10), drive(2, day(1), distance: 30), drive(3, day(1), distance: nil)]
        var filter = ActivityFilter()
        filter.minimumDistance = 15
        XCTAssertEqual(filter.drives(entries, units: units).map(\.id), [2])
        filter.minimumDistance = nil; filter.maximumDistance = 15
        XCTAssertEqual(filter.drives(entries, units: units).map(\.id), [1], "An unknown distance is not a short one")
    }

    func testAChargeIsFastByTheChargersWordAndByItsPowerUntilThen() {
        XCTAssertEqual(charge(1).kind, .slow)
        XCTAssertEqual(charge(1, added: 40, minutes: 30).kind, .fast)
        XCTAssertEqual(charge(1, added: 5, minutes: 60, isFast: true).kind, .fast, "A slow top-up at a fast charger")
        XCTAssertEqual(ActivityFilter(chargeKind: .fast).charges([charge(1), charge(2, isFast: true)]).map(\.id), [2])
    }

    func testOnlyTheChoicesThatApplyAreCounted() {
        let filter = ActivityFilter(search: "x", from: day(1), through: day(2), minimumDistance: 4, chargeKind: .slow)
        XCTAssertEqual(filter.driveChoices, 2)
        XCTAssertEqual(filter.chargeChoices, 2)
        XCTAssertEqual(ActivityFilter().driveChoices, 0)
    }

    // MARK: - Days

    func testEntriesAreGroupedByTheDayTheyStarted() {
        let entries = [drive(1, day(3, hour: 22)), drive(2, day(3, hour: 1)), drive(3, day(1)), drive(4, nil)]
        let days = ActivityDay.group(entries, by: \.start, calendar: calendar)
        XCTAssertEqual(days.map { $0.entries.map(\.id) }, [[1, 2], [3], [4]])
    }

    func testDaysAreNamedRelativeToToday() {
        let title = { (date: Date?) in
            ActivityDay<DriveEntry>.title(date, now: self.day(10), calendar: self.calendar, locale: self.english)
        }
        XCTAssertEqual(title(day(10, hour: 1)), "Today")
        XCTAssertEqual(title(day(9, hour: 1)), "Yesterday")
        XCTAssertEqual(title(nil), "Date not reported")
        XCTAssertFalse(title(day(1)).contains("2026"))
        XCTAssertTrue(title(calendar.date(byAdding: .year, value: -1, to: day(1))).contains("2025"))
    }

    // MARK: - Totals

    func testEfficiencyIsWeightedByDistance() {
        let totals = DriveTotals([drive(1, nil, distance: 1, energy: 1), drive(2, nil, distance: 99, energy: 9), drive(3, nil, energy: nil)])
        XCTAssertEqual(totals.efficiency ?? 0, 100, accuracy: 0.001)
        XCTAssertEqual(totals.distance, 110)
        XCTAssertNil(DriveTotals([]).efficiency)
    }

    func testAChargeWithNoPriceIsNotAFreeOne() throws {
        XCTAssertNil(ChargeTotals([charge(1)]).cost)
        XCTAssertNil(ChargeTotals([charge(1)]).pricePerKWh)
        let totals = ChargeTotals([charge(1), charge(2, used: 25, cost: 10, isFast: true)])
        XCTAssertEqual(totals.cost, 10)
        XCTAssertEqual(try XCTUnwrap(totals.pricePerKWh), 0.4, accuracy: 0.0001)
        XCTAssertEqual(totals.fastShare, 0.5)
    }

    /// A session with a price and no energy used to add its cost to the top of the
    /// division and nothing to the bottom.
    func testThePriceOfAUnitComesOnlyFromSessionsThatHaveBoth() throws {
        let totals = ChargeTotals([charge(1, used: 25, cost: 10), charge(2, added: nil, used: nil, cost: 30)])
        XCTAssertEqual(totals.cost, 40, "It was still paid")
        XCTAssertEqual(try XCTUnwrap(totals.pricePerKWh), 0.4, accuracy: 0.0001)
        let unmetered = ChargeTotals([charge(1, added: 20, used: 0, cost: 10)])
        XCTAssertEqual(unmetered.pricePerKWh, 0.5, "A meter reading nothing is no meter, as on the charge's own page")
    }

    func testTheStoreReportsNoTariffAsZero() throws {
        let json = #"{"charge_id":9,"start_date":"2026-01-01T10:00:00Z","cost":0}"#
        let dto = try JSONDecoder.kilowise.decode(ChargeSummaryDTO.self, from: Data(json.utf8))
        let entry = ChargeEntry(ChargeRecord(serverID: UUID(), carID: 1, dto: dto))
        XCTAssertNil(entry.cost)
        XCTAssertNil(entry.coordinate)
    }

    // MARK: - Empty states

    func testEachReasonForAnEmptyListIsItsOwn() {
        func state(_ total: Int, _ matching: Int, collecting: Bool = false, offline: Bool = false) -> ActivityListState {
            .resolve(total: total, matching: matching, isCollecting: collecting, isOffline: offline)
        }
        XCTAssertEqual(state(0, 0, collecting: true), .collecting)
        XCTAssertEqual(state(0, 0, collecting: true, offline: true), .offline)
        XCTAssertEqual(state(0, 0), .empty)
        XCTAssertEqual(state(5, 0, offline: true), .noMatches)
        XCTAssertEqual(state(5, 2, collecting: true, offline: true), .list)
    }

    func testTheFilterOffersTheUsualPlacesFirst() {
        XCTAssertEqual(ActivityPlaces.frequent(["B", "A", nil, "A", "C"], limit: 2), ["A", "B"])
    }
}
