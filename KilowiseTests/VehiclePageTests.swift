import XCTest
@testable import Kilowise

final class VehiclePageTests: XCTestCase {
    private let english = Locale(identifier: "en")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Switcher

    private func item(state: String?, readAt: Date?, isLive: Bool) -> VehicleSwitcherItem {
        VehicleSwitcherItem(id: 1, name: "Aurora", state: state, readAt: readAt, isSelected: true, isLive: isLive)
    }

    func testAStateIsAlwaysDatedUnlessItIsLive() {
        let old = item(state: "Asleep", readAt: now.addingTimeInterval(-240), isLive: false)
        XCTAssertTrue(old.caption(now: now, locale: english)?.hasPrefix("Asleep · ") == true)
        XCTAssertTrue(old.caption(now: now, locale: english)?.contains("4") == true)
        XCTAssertEqual(item(state: "Driving", readAt: now, isLive: true).caption(now: now, locale: english), "Driving")
        XCTAssertNil(item(state: nil, readAt: nil, isLive: false).caption(now: now, locale: english))
    }

    func testSwitcherNeighborsWrapInBothDirections() {
        let one = [VehicleSwitcherItem(id: 1, name: "Aurora", state: "Parked", readAt: now, isSelected: true, isLive: false)]
        XCTAssertNil(VehicleSwitcherItem.neighbor(of: 1, in: one, step: 1))

        let two = [
            VehicleSwitcherItem(id: 1, name: "Aurora", state: "Parked", readAt: now, isSelected: true, isLive: false),
            VehicleSwitcherItem(id: 2, name: "Comet", state: "Asleep", readAt: now, isSelected: false, isLive: false)
        ]
        XCTAssertEqual(VehicleSwitcherItem.neighbor(of: 1, in: two, step: 1)?.id, 2)
        XCTAssertEqual(VehicleSwitcherItem.neighbor(of: 1, in: two, step: -1)?.id, 2)
        XCTAssertEqual(VehicleSwitcherItem.neighbor(of: 2, in: two, step: 1)?.id, 1)

        let three = two + [
            VehicleSwitcherItem(id: 3, name: "Voyager", state: "Charging", readAt: now, isSelected: false, isLive: false)
        ]
        XCTAssertEqual(VehicleSwitcherItem.neighbor(of: 1, in: three, step: -1)?.id, 3)
        XCTAssertEqual(VehicleSwitcherItem.neighbor(of: 3, in: three, step: 1)?.id, 1)
    }

    func testSwitcherSemanticTonesAndBatteryText() {
        let driving = VehicleSwitcherItem(
            id: 1, name: "Aurora", activity: .driving, state: "Driving",
            batteryLevel: 71, batteryFraction: 0.71, readAt: now, isSelected: true, isLive: true
        )
        XCTAssertEqual(driving.batteryText, "71%")
        XCTAssertEqual(driving.liveTone, .live)
        XCTAssertEqual(driving.stateTone, .live)

        let fastCharging = VehicleSwitcherItem(
            id: 2, name: "Comet", activity: .charging, state: "Charging",
            batteryLevel: 41, batteryFraction: 0.41, isFastCharging: true, readAt: now, isSelected: true, isLive: true
        )
        XCTAssertEqual(fastCharging.liveTone, .fast)
        XCTAssertEqual(fastCharging.batteryTone, .fast)

        let lowParked = VehicleSwitcherItem(
            id: 3, name: "Voyager", activity: .parked, state: "Parked",
            batteryLevel: 9, batteryFraction: 0.09, readAt: now, isSelected: false, isLive: false
        )
        XCTAssertEqual(lowParked.batteryTone, .alert)
        XCTAssertEqual(lowParked.stateTone, .neutral)
    }

    @MainActor
    func testSwitcherSwipeRubberBandIsSymmetricAndBounded() {
        XCTAssertEqual(rubberBand(0), 0)
        XCTAssertEqual(rubberBand(-60), -rubberBand(60), accuracy: 0.0001)
        XCTAssertLessThan(rubberBand(500, limit: 34), 34)
        XCTAssertGreaterThan(rubberBand(60, limit: 34), 10)
    }

    func testOnlyASidewaysSwipeSwitchesCars() {
        XCTAssertEqual(vehicleStep(translation: CGSize(width: -80, height: 10)), 1)
        XCTAssertEqual(vehicleStep(translation: CGSize(width: 80, height: 10)), -1)
        XCTAssertEqual(vehicleStep(translation: CGSize(width: -80, height: 10), layoutDirection: .rightToLeft), -1)
        XCTAssertNil(vehicleStep(translation: CGSize(width: -80, height: 70)), "That was a scroll")
        XCTAssertNil(vehicleStep(translation: CGSize(width: -30, height: 0)), "That was a twitch")
    }

    // MARK: - Charge chart

    func testSessionSummaryDistinguishesEstimatedAndObservedStarts() {
        let late = model(session([(0, 50, 15)]), startedAt: now.addingTimeInterval(-7200))
        XCTAssertEqual(late.startPercent, 30)
        XCTAssertTrue(late.startIsEstimated)
        let whole = model(session([(0, 50, 0), (5, 52, 1)]), startedAt: now)
        XCTAssertEqual(whole.startPercent, 50)
        XCTAssertFalse(whole.startIsEstimated)
    }

    func testMissingStartDoesNotPromoteALateReadingToInitialCharge() {
        let late = model(session([(0, 50, 0)]), startedAt: now.addingTimeInterval(-7200))
        XCTAssertNil(late.startPercent)
        XCTAssertNil(model(session([])).startPercent)
    }

    func testOvernightChargeEndsAtTheActualLimitTime() throws {
        let projection = ChargeProjection(start: now, level: 12, limit: 90, initialRate: 7, shape: .flat)
        let chart = model(session([(0, 12, 0)]), projection: projection)
        let last = try XCTUnwrap(chart.forecast.last)
        XCTAssertEqual(last.percent, 90)
        XCTAssertEqual(last.date, projection.completesAt)
        XCTAssertEqual(chart.timeDomain.upperBound, last.date)
        XCTAssertLessThanOrEqual(chart.forecast.count, 74)
    }

    func testCompleteAndShortChargesHaveNoPhantomForecast() {
        let done = ChargeProjection(start: now, level: 80, limit: 80, initialRate: 0, shape: .flat)
        XCTAssertTrue(model(session([]), projection: done).forecast.isEmpty)
        let brief = ChargeProjection(start: now, level: 79, limit: 80, initialRate: 90, shape: .flat)
        XCTAssertEqual(model(session([]), projection: brief).forecast.map(\.date), [now, brief.completesAt!])
    }

    private func session(_ readings: [(minutes: Double, level: Double, energy: Double)]) -> LiveChargeSession {
        var session = LiveChargeSession()
        for reading in readings {
            session.record(
                date: now.addingTimeInterval(reading.minutes * 60),
                level: reading.level, power: 7, energyAdded: reading.energy, range: nil
            )
        }
        return session
    }

    private func model(
        _ session: LiveChargeSession, projection: ChargeProjection? = nil, startedAt: Date? = nil, energy: Double? = nil
    ) -> ChargeChartModel {
        ChargeChartModel(
            session: session, projection: projection, chargeStartedAt: startedAt,
            energyAdded: energy, usableCapacity: 75, now: now
        )
    }

    func testTheStretchBeforeTheAppWasOpenedEndsWhereTheLineBegins() {
        let drawn = model(
            session([(0, 40, 7.5), (30, 50, 15)]), startedAt: now.addingTimeInterval(-3_600), energy: 15
        )
        XCTAssertEqual(drawn.inferred.map(\.percent), [30, 40], "10% had gone in by the first reading, not 20%")
    }

    func testNothingIsInferredWhenTheWholeChargeWasWatched() {
        XCTAssertTrue(model(session([(0, 40, 7.5), (30, 50, 15)]), startedAt: now, energy: 15).inferred.isEmpty)
    }

    func testAStaleStartIsNotDrawn() {
        let days = now.addingTimeInterval(-3 * 86_400)
        XCTAssertEqual(model(session([(0, 40, 1), (30, 50, 8)]), startedAt: days).began, now)
    }

    func testWithoutAForecastOnlyTheMeasurementIsDrawn() {
        let drawn = model(session([(0, 40, 1), (30, 50, 8)]))
        XCTAssertTrue(drawn.forecast.isEmpty)
        XCTAssertNil(drawn.limit)
        XCTAssertTrue(drawn.isDrawable)
        XCTAssertFalse(model(session([(0, 40, 1)])).isDrawable, "One reading is not a line")
    }

    func testTheReadoutSaysWhichSideOfNowItIsOn() throws {
        let projection = try XCTUnwrap(ChargeProjection.make(
            level: 50, limit: 80, observedRate: 20, power: 15, usableCapacity: 75, hoursToFull: nil, profile: nil, now: now
        ))
        let drawn = model(session([(-30, 40, 1), (0, 50, 8)]), projection: projection)
        XCTAssertEqual(drawn.reading(at: now.addingTimeInterval(-1_800))?.isForecast, false)
        XCTAssertEqual(drawn.reading(at: .distantFuture)?.isForecast, true)
        XCTAssertEqual(drawn.timeDomain.lowerBound, now.addingTimeInterval(-1_800))
        XCTAssertEqual(drawn.timeDomain.upperBound, projection.completesAt)
        XCTAssertGreaterThanOrEqual(drawn.chargeDomain.upperBound, 80)
    }

    // MARK: - Telemetry

    func testGapsInTheReadingsAreLeftOutRatherThanDrawnAsZero() throws {
        let series = TelemetrySeries(
            id: "speed", title: "Speed", unit: "km/h", tone: .live,
            readings: [(now, 10), (now.addingTimeInterval(1), nil), (now.addingTimeInterval(2), 30)]
        )
        XCTAssertEqual(series.samples.map(\.value), [10, 30])
        XCTAssertEqual(series.summary, .init(minimum: 10, average: 20, maximum: 30))
        XCTAssertEqual(series.sample(nearest: now.addingTimeInterval(3))?.value, 30)
        XCTAssertFalse(TelemetrySeries(id: "x", title: "x", unit: "", tone: .live, readings: [(now, 1)]).isDrawable)
    }

    func testSparklinePointsStayInTheUnitSquare() {
        XCTAssertEqual(MiniSparkline.points([0, 5, 10], includesZero: false).map(\.y), [1, 0.5, 0])
        XCTAssertEqual(MiniSparkline.points([5, 10], includesZero: true).map(\.y), [0.5, 0])
        XCTAssertEqual(MiniSparkline.points([4, 4], includesZero: false).map(\.y), [0.5, 0.5])
        XCTAssertTrue(MiniSparkline.points([4], includesZero: false).isEmpty)
        let dampened = MiniSparkline.points([75.0, 74.7], includesZero: false, minimumSpan: 6).map(\.y)
        XCTAssertEqual(dampened[0], 0.475, accuracy: 0.001)
        XCTAssertEqual(dampened[1], 0.525, accuracy: 0.001)
    }

    @MainActor
    func testThePowerBarNeverOverflows() {
        XCTAssertEqual(PowerBar.fraction(0), 0)
        XCTAssertEqual(PowerBar.fraction(900), 1)
        XCTAssertEqual(PowerBar.fraction(-80), 1)
        XCTAssertGreaterThan(PowerBar.fraction(-20), PowerBar.fraction(20), "Regeneration has a smaller range to fill")
    }

    // MARK: - Demo

    func testTheDemoCarHasNoFutureTrips() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let midnight = calendar.startOfDay(for: now)
        for hour in [0.5, 9, 19, 22.25, 23.5] {
            let moment = midnight.addingTimeInterval(hour * 3_600)
            let samples = DemoAnalyticsFactory.samples(now: moment, calendar: calendar)
            let ends = samples.drives.map { $0.date.addingTimeInterval(Double($0.durationMinutes ?? 0) * 60) }
                + samples.charges.map { $0.date.addingTimeInterval(Double($0.durationMinutes ?? 0) * 60) }
            XCTAssertTrue(ends.allSatisfy { $0 <= moment }, "At \(hour)h the demo has something that has not happened yet")
        }
    }

    // MARK: - Latest activity

    private func drive(end: String) throws -> DriveRecord {
        let json = #"{"drive_id":7,"start_date":"\#(end)","end_date":"\#(end)","start_address":"Home"}"#
        return DriveRecord(
            serverID: UUID(), carID: 1,
            dto: try JSONDecoder.kilowise.decode(DriveSummaryDTO.self, from: Data(json.utf8))
        )
    }

    private func charge(end: String) throws -> ChargeRecord {
        let json = #"{"charge_id":9,"start_date":"\#(end)","end_date":"\#(end)"}"#
        return ChargeRecord(
            serverID: UUID(), carID: 1,
            dto: try JSONDecoder.kilowise.decode(ChargeSummaryDTO.self, from: Data(json.utf8))
        )
    }

    func testTheLatestActivityIsWhicheverEndedLast() throws {
        let earlier = "2026-01-01T10:00:00Z", later = "2026-01-02T10:00:00Z"
        XCTAssertEqual(LatestActivity.latest(drive: try drive(end: later), charge: try charge(end: earlier))?.route, .drive(7))
        XCTAssertEqual(LatestActivity.latest(drive: try drive(end: earlier), charge: try charge(end: later))?.route, .charge(9))
        XCTAssertEqual(LatestActivity.latest(drive: nil, charge: try charge(end: later))?.route, .charge(9))
        XCTAssertNil(LatestActivity.latest(drive: nil, charge: nil))
    }

    func testAPhoneListsTodayAndOtherwiseTheLastThing() throws {
        let records = try (0..<5).map { try drive(end: "2026-01-02T1\($0):00:00Z") }
        let today = records.map { LatestActivity.drive(DriveEntry($0)) }
        let last = LatestActivity.charge(ChargeEntry(try charge(end: "2026-01-01T10:00:00Z")))

        let quiet = NowHistory(latest: last).summary(limit: 3)
        XCTAssertEqual(quiet?.isToday, false)
        XCTAssertEqual(quiet?.activities, [last])
        let busy = NowHistory(latest: today[0], today: today).summary(limit: 3)
        XCTAssertEqual(busy?.isToday, true)
        XCTAssertEqual(busy?.activities, Array(today.prefix(3)))
        XCTAssertEqual(NowHistory(latest: today[0], today: today).summary(limit: nil)?.activities.count, 5)
        XCTAssertNil(NowHistory().summary(limit: 3))
    }

    func testARouteNamesWhicheverEndIsKnown() throws {
        let record = try drive(end: "2026-01-01T10:00:00Z")
        XCTAssertEqual(DriveEntry(record).route(locale: english), "Home → —")
        record.startAddress = nil
        XCTAssertEqual(DriveEntry(record).route(locale: english), "Route not reported")
    }

    private func driveEntry(id: Int) -> LatestActivity {
        .drive(DriveEntry(
            id: id, cacheKey: "drive-\(id)", start: now, end: now,
            origin: "Home", destination: "Office", distance: 12, minutes: 20,
            energy: 2.1, efficiency: 175, startLevel: 80, endLevel: 76, outsideTemperature: 18
        ))
    }

    private func chargeEntry(id: Int, fast: Bool) -> LatestActivity {
        .charge(ChargeEntry(
            id: id, cacheKey: "charge-\(id)", start: now, end: now,
            address: fast ? "Supercharger" : "Home", energyAdded: 20, energyUsed: 21,
            cost: nil, minutes: fast ? 20 : 180, startLevel: 40, endLevel: 80,
            coordinate: nil, peakPower: fast ? 150 : 7, isFastCharger: fast
        ))
    }

    func testActivityStackRotatesGradientsPerCategoryWithoutAdjacentDuplicates() {
        XCTAssertTrue(LatestActivity.stackGradients(for: []).isEmpty)
        XCTAssertEqual(LatestActivity.stackGradients(for: [driveEntry(id: 1)]), [Palette.driveCards[0]])

        let eightDrives = (1...8).map(driveEntry)
        let driveGradients = LatestActivity.stackGradients(for: eightDrives)
        XCTAssertEqual(Array(driveGradients.prefix(6)), Palette.driveCards)
        XCTAssertEqual(driveGradients[6], Palette.driveCards[0])
        XCTAssertEqual(driveGradients[7], Palette.driveCards[1])
        XCTAssertTrue(zip(driveGradients, driveGradients.dropFirst()).allSatisfy { $0 != $1 })

        let mixed = [
            driveEntry(id: 10),
            chargeEntry(id: 20, fast: true),
            driveEntry(id: 11),
            chargeEntry(id: 21, fast: false),
            chargeEntry(id: 22, fast: false),
            chargeEntry(id: 23, fast: true),
            driveEntry(id: 12)
        ]
        XCTAssertEqual(LatestActivity.stackGradients(for: mixed), [
            Palette.driveCards[0],
            Palette.fastChargeCards[0],
            Palette.driveCards[1],
            Palette.chargeCards[0],
            Palette.chargeCards[1],
            Palette.fastChargeCards[1],
            Palette.driveCards[2]
        ])
    }
}
