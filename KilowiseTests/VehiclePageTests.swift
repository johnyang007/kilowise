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

    // MARK: - Charge chart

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
            dto: try JSONDecoder.tessalytics.decode(DriveSummaryDTO.self, from: Data(json.utf8))
        )
    }

    private func charge(end: String) throws -> ChargeRecord {
        let json = #"{"charge_id":9,"start_date":"\#(end)","end_date":"\#(end)"}"#
        return ChargeRecord(
            serverID: UUID(), carID: 1,
            dto: try JSONDecoder.tessalytics.decode(ChargeSummaryDTO.self, from: Data(json.utf8))
        )
    }

    func testTheLatestActivityIsWhicheverEndedLast() throws {
        let earlier = "2026-01-01T10:00:00Z", later = "2026-01-02T10:00:00Z"
        XCTAssertEqual(LatestActivity.latest(drive: try drive(end: later), charge: try charge(end: earlier))?.route, .drive(7))
        XCTAssertEqual(LatestActivity.latest(drive: try drive(end: earlier), charge: try charge(end: later))?.route, .charge(9))
        XCTAssertEqual(LatestActivity.latest(drive: nil, charge: try charge(end: later))?.route, .charge(9))
        XCTAssertNil(LatestActivity.latest(drive: nil, charge: nil))
    }

    func testARouteNamesWhicheverEndIsKnown() throws {
        let record = try drive(end: "2026-01-01T10:00:00Z")
        XCTAssertEqual(DriveEntry(record).route(locale: english), "Home → —")
        record.startAddress = nil
        XCTAssertEqual(DriveEntry(record).route(locale: english), "Route not reported")
    }
}
