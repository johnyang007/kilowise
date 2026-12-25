import MapKit
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import Kilowise

private let shanghai: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar
}()

private func at(_ month: Int, _ day: Int, hour: Int = 12) -> Date { at(2026, month, day, hour: hour) }

private func at(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
    shanghai.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

private func drive(
    _ id: Int, _ start: Date?, distance: Double? = 10, energy: Double? = 1.5, temperature: Double? = nil,
    stops: [VisitedEndpoint] = []
) -> DriveEntry {
    DriveEntry(
        id: id, cacheKey: "\(id)", start: start, end: start, origin: nil, destination: nil, distance: distance,
        minutes: 20, energy: energy, efficiency: nil, startLevel: nil, endLevel: nil,
        outsideTemperature: temperature, stops: stops
    )
}

private func charge(_ id: Int, _ start: Date?, added: Double = 20, isFast: Bool = false) -> ChargeEntry {
    ChargeEntry(
        id: id, cacheKey: "\(id)", start: start, end: start, address: "Home", energyAdded: added, energyUsed: nil,
        cost: 5, minutes: 240, startLevel: nil, endLevel: nil, coordinate: nil, peakPower: nil, isFastCharger: isFast
    )
}

final class InsightsFiguresTests: XCTestCase {
    private let now = at(5, 20, hour: 9)

    func testComparisonBoundsAreAdjacentAndYearUsesSameDates() throws {
        let month = try XCTUnwrap(InsightsPeriod.month.previousRange(now: now, calendar: shanghai))
        XCTAssertEqual(month, at(3, 22, hour: 0)..<at(4, 21, hour: 0))
        let year = try XCTUnwrap(InsightsPeriod.year.previousRange(now: now, calendar: shanghai))
        XCTAssertEqual(year, at(2025, 1, 1, hour: 0)..<at(2025, 5, 21, hour: 0))
    }

    func testChargingBreakdownUsesOnlyTheSelectedPeriod() {
        let snapshot = InsightsSnapshot(period: .month, drives: [], charges: [
            charge(1, at(3, 1)), charge(2, at(5, 2)), charge(3, at(5, 7), added: 60, isFast: true)
        ], units: .metricDefaults, now: now, calendar: shanghai)
        XCTAssertEqual(snapshot.sessions.map(\.id), [3, 2])
        XCTAssertEqual(snapshot.charges.fastShare, 0.75)
        XCTAssertEqual(snapshot.sessions.filter { $0.kind == .slow }.map(\.id), [2])
    }

    func testComparisonsNeedHistoryAndActualPrices() throws {
        func snapshot(_ charges: [ChargeEntry]) -> InsightsSnapshot {
            InsightsSnapshot(period: .month, drives: [], charges: charges, units: .metricDefaults, now: now, calendar: shanghai)
        }
        XCTAssertNil(snapshot([charge(1, at(4, 1))]).comparison)
        let old = charge(1, at(1, 1))
        let prior = [old, charge(2, at(4, 20)), charge(3, at(4, 2), isFast: true)]
        XCTAssertNil(snapshot(prior).comparison?.savings)
        let comparison = try XCTUnwrap(snapshot(prior + [charge(4, at(4, 21))]).comparison)
        XCTAssertEqual(comparison.savings, 5)
        XCTAssertEqual(comparison.previousFast, 1)
        XCTAssertEqual(comparison.currentFast, 0)
    }

    func testNewPlacesUseEarlierHistoryBeyondThePreviousPeriod() throws {
        func stop(_ date: Date, _ lat: Double) -> VisitedEndpoint {
            VisitedEndpoint(date: date, label: nil, latitude: lat, longitude: 121)
        }
        let drives = [
            drive(1, at(1, 1), stops: [stop(at(1, 1), 31)]),
            drive(2, at(5, 1), stops: [stop(at(5, 1), 31.0005)]),
            drive(3, at(5, 2), stops: [stop(at(5, 2), 31.01)])
        ]
        let snapshot = InsightsSnapshot(period: .month, drives: drives, charges: [], units: .metricDefaults, now: now, calendar: shanghai)
        let ids = try XCTUnwrap(snapshot.comparison?.newPlaces)
        XCTAssertEqual(snapshot.places.filter { ids.contains($0.id) }.map(\.latitude), [31.01])
    }

    // MARK: - Period

    func testThirtyDaysIncludesTodayAndEndsAtTheNextMidnight() throws {
        let range = try XCTUnwrap(InsightsPeriod.month.range(now: now, calendar: shanghai))
        XCTAssertEqual(range.lowerBound, at(4, 21, hour: 0))
        XCTAssertEqual(range.upperBound, at(5, 21, hour: 0))
    }

    func testThisYearStartsOnTheFirstOfJanuary() throws {
        let range = try XCTUnwrap(InsightsPeriod.year.range(now: now, calendar: shanghai))
        XCTAssertEqual(range.lowerBound, at(1, 1, hour: 0))
        XCTAssertEqual(range.upperBound, at(5, 21, hour: 0))
    }

    func testPastYearIs365CalendarDaysAndStableUntilMidnight() throws {
        let range = try XCTUnwrap(InsightsPeriod.pastYear.range(now: now, calendar: shanghai))
        XCTAssertEqual(range.lowerBound, at(2025, 5, 21, hour: 0))
        XCTAssertEqual(range.upperBound, at(5, 21, hour: 0))
        XCTAssertEqual(range, InsightsPeriod.pastYear.range(now: at(5, 20, hour: 23), calendar: shanghai))
        XCTAssertEqual(InsightsPeriod.pastYear.column, .month)
        XCTAssertNil(InsightsPeriod(rawValue: "all"))
    }

    /// The range names a cached path, so it must not change through the day.
    func testTheRangeIsTheSameAllDay() {
        XCTAssertEqual(
            InsightsPeriod.month.range(now: at(5, 20, hour: 0), calendar: shanghai),
            InsightsPeriod.month.range(now: at(5, 20, hour: 23), calendar: shanghai)
        )
    }

    func testASnapshotCountsOnlyItsPeriod() {
        let drives = [
            drive(1, at(5, 20, hour: 8)), drive(2, at(4, 21, hour: 0)), drive(3, at(4, 20, hour: 23)),
            drive(4, at(2025, 12, 31)), drive(5, nil), drive(6, at(2025, 5, 20))
        ]
        func count(_ period: InsightsPeriod) -> Int {
            InsightsSnapshot(
                period: period, drives: drives, charges: [], units: .metricDefaults, now: now, calendar: shanghai
            ).drives.count
        }
        XCTAssertEqual(count(.month), 2)
        XCTAssertEqual(count(.year), 3)
        XCTAssertEqual(count(.pastYear), 4)
    }

    // MARK: - Columns

    func testColumnsJoinDrivingAndChargingOfTheSameMonth() {
        let columns = InsightsColumn.make(
            drives: [drive(1, at(3, 2)), drive(2, at(3, 30)), drive(3, at(5, 1))],
            charges: [charge(1, at(3, 9)), charge(2, at(4, 9))],
            by: .month, calendar: shanghai
        )
        XCTAssertEqual(columns.map(\.start), [at(3, 1, hour: 0), at(4, 1, hour: 0), at(5, 1, hour: 0)])
        XCTAssertEqual(columns.map(\.drives.count), [2, 0, 1])
        XCTAssertEqual(columns.map(\.charges.count), [1, 1, 0])
    }

    func testAShortHopIsNeverTheWorstDay() throws {
        let columns = InsightsColumn.make(
            drives: [
                drive(1, at(5, 1), distance: 100, energy: 15), drive(2, at(5, 2), distance: 80, energy: 16),
                drive(3, at(5, 3), distance: 1, energy: 0.9)
            ],
            charges: [], by: .day, calendar: shanghai
        )
        let extremes = try XCTUnwrap(InsightsColumn.extremes(columns))
        XCTAssertEqual(extremes.best.start, at(5, 1, hour: 0))
        XCTAssertEqual(extremes.worst.start, at(5, 2, hour: 0))
        XCTAssertNil(InsightsColumn.extremes(Array(columns.prefix(1))), "One day has nothing to be compared with")
    }

    // MARK: - Temperature

    func testBandsAreWeightedByDistanceAndSpanZero() {
        let bands = TemperatureBand.bands([
            drive(1, nil, distance: 90, energy: 18, temperature: -2), drive(2, nil, distance: 10, energy: 4, temperature: -4),
            drive(3, nil, distance: 50, energy: 7, temperature: 21), drive(4, nil, distance: 50, energy: 8, temperature: 24),
            drive(5, nil, temperature: nil)
        ], units: .metricDefaults)
        XCTAssertEqual(bands.map(\.lower), [-5, 20])
        XCTAssertEqual(bands.map(\.efficiency), [220, 150])
        XCTAssertEqual(TemperatureBand.coldPenalty(bands)?.ratio ?? 0, 220.0 / 150 - 1, accuracy: 0.0001)
    }

    func testNoColdPenaltyWhereTheColdIsThriftiestOrBarelyDriven() {
        func band(_ lower: Double, _ efficiency: Double, _ drives: Int) -> TemperatureBand {
            TemperatureBand(lower: lower, width: 5, efficiency: efficiency, drives: drives)
        }
        XCTAssertNil(TemperatureBand.coldPenalty([band(0, 140, 5), band(20, 160, 5)]))
        XCTAssertNil(TemperatureBand.coldPenalty([band(-10, 300, 1), band(20, 160, 5)]))
        // One drive at -10 is not what the figure was worked out from.
        let penalty = TemperatureBand.coldPenalty([band(-10, 300, 1), band(0, 200, 5), band(20, 160, 5)])
        XCTAssertEqual(penalty?.band.lower, 0)
        XCTAssertEqual(penalty?.ratio ?? 0, 0.25, accuracy: 0.0001)
    }

    // MARK: - The picture on the card

    /// The path for all time stayed up under "30 days" once the server was out of reach.
    func testAPictureOfAnotherPeriodNeverStandsIn() throws {
        func drawing(_ footprint: Footprint?, _ period: InsightsPeriod) -> FootprintDrawing? {
            FootprintDrawing(footprint, snapshot: InsightsSnapshot(period: period, drives: [], charges: [], units: .metricDefaults))
        }
        let path = Footprint.ready([[.init(latitude: 1, longitude: 1), .init(latitude: 2, longitude: 2)]])
        let allTime = try XCTUnwrap(drawing(path, .pastYear))
        XCTAssertNil(drawing(nil, .month))
        XCTAssertNotNil(drawing(.offline, .month), "The places are still drawn")
        XCTAssertFalse(allTime.canStandIn(for: nil))
        XCTAssertFalse(allTime.canStandIn(for: drawing(.offline, .month)))
        XCTAssertFalse(allTime.canStandIn(for: drawing(path, .month)))
        XCTAssertFalse(allTime.canStandIn(for: drawing(.offline, .pastYear)), "A path that is gone")
        XCTAssertTrue(allTime.canStandIn(for: drawing(.ready([[.init(latitude: 1, longitude: 1), .init(latitude: 3, longitude: 3)]]), .pastYear)))
    }

    func testFootprintPictureCacheInputs() throws {
        func key(_ period: InsightsPeriod = .month, end: Double = 2, dark: Bool = false, width: CGFloat = 300) throws -> FootprintPictureKey {
            let snapshot = InsightsSnapshot(period: period, drives: [], charges: [], units: .metricDefaults)
            let route = Footprint.ready([[.init(latitude: 1, longitude: 1), .init(latitude: end, longitude: 2)]])
            return FootprintPictureKey(size: CGSize(width: width, height: 200), isDark: dark,
                                       drawing: try XCTUnwrap(FootprintDrawing(route, snapshot: snapshot)))
        }
        let original = try key()
        XCTAssertEqual(original, try key())
        XCTAssertNotEqual(original, try key(.pastYear))
        XCTAssertNotEqual(original, try key(end: 3))
        XCTAssertNotEqual(original, try key(dark: true))
        XCTAssertNotEqual(original, try key(width: 301))
    }

    @MainActor
    func testFootprintRejectsWhiteBaseBeforeAddingTheRoute() throws {
        func base(road: Bool) throws -> CGImage {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 260)).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 320, height: 260))
                UIColor.black.setFill()
                context.fill(CGRect(x: 8, y: 238, width: 60, height: 14)) // attribution
                if road {
                    UIColor.lightGray.setFill()
                    context.fill(CGRect(x: 0, y: 124, width: 320, height: 3))
                }
            }
            return try XCTUnwrap(image.cgImage)
        }
        XCTAssertTrue(RoutePicture.isWhiteFootprintBase(try base(road: false)))
        XCTAssertFalse(RoutePicture.isWhiteFootprintBase(try base(road: true)))
    }

    @MainActor
    func testFootprintPreviewResumesAndRetriesEvenWithUnchangedCoordinates() async throws {
        let snapshot = InsightsSnapshot(period: .month, drives: [], charges: [], units: .metricDefaults)
        let path = Footprint.ready([[.init(latitude: 1, longitude: 1), .init(latitude: 2, longitude: 2)]])
        let key = FootprintPictureKey(size: CGSize(width: 320, height: 260), isDark: false,
                                      drawing: try XCTUnwrap(FootprintDrawing(path, snapshot: snapshot)))
        XCTAssertNil(FootprintPreviewRequest(key: key, isActive: false, revision: 1))
        let request = try XCTUnwrap(FootprintPreviewRequest(key: key, isActive: true, revision: 1))
        XCTAssertNotEqual(request, FootprintPreviewRequest(key: key, isActive: true, revision: 2))

        let image = UIImage()
        var attempts = 0
        let recovered = await request.render(retryDelay: .zero) {
            attempts += 1
            return attempts == 1 ? nil : image
        }
        XCTAssertTrue(recovered === image)
        XCTAssertEqual(attempts, 2)

        attempts = 0
        let unavailable = await request.render(retryDelay: .zero) {
            attempts += 1
            return nil
        }
        XCTAssertNil(unavailable)
        XCTAssertEqual(attempts, 2, "Do not loop while offline")

        let cancelled = Task { @MainActor in
            var count = 0
            _ = await request.render(retryDelay: .zero) {
                count += 1
                withUnsafeCurrentTask { $0?.cancel() }
                return nil
            }
            return count
        }
        let count = await cancelled.value
        XCTAssertEqual(count, 1, "Leaving the card cancels the retry")
    }

    @MainActor
    func testMapKeepsOverlaysUntilThePathChanges() throws {
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let coordinator = FootprintMapCanvas.Coordinator()
        let line = [CoordinateDTO(latitude: 30, longitude: 110), CoordinateDTO(latitude: 31, longitude: 111)]
        coordinator.updateLines([line], on: map)
        XCTAssertEqual(map.overlays.count, 2)
        let first = try XCTUnwrap(map.overlays.first as? MKMultiPolyline)
        coordinator.updateLines([line], on: map)
        XCTAssertTrue(first === map.overlays.first as? MKMultiPolyline)
        coordinator.updateLines(Array(repeating: line, count: 5000), on: map)
        XCTAssertEqual(map.overlays.count, 1)
        XCTAssertEqual((map.overlays.first as? MKMultiPolyline)?.polylines.count, 5000)
        coordinator.updateLines([], on: map)
        XCTAssertTrue(map.overlays.isEmpty)
    }

    @MainActor
    func testALandscapePictureNeverWidensThePortraitColumn() {
        func bitmap(width: CGFloat, height: CGFloat) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { context in
                UIColor.systemBlue.setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        func columnSize(image: UIImage, height: CGFloat, in container: CGSize) -> CGSize {
            let column = VStack(spacing: DS.cardSpacing) {
                FootprintPreviewSurface(image: image, segments: [], height: height)
            }
            .padding(.horizontal, DS.pagePadding)
            .readableColumn()
            return UIHostingController(rootView: column).sizeThatFits(in: container)
        }

        let portrait = CGSize(width: 393, height: 852)
        let fromPhoneLandscape = columnSize(image: bitmap(width: 688, height: 260), height: 260, in: portrait)
        XCTAssertEqual(fromPhoneLandscape.width, portrait.width, accuracy: 0.5)
        XCTAssertEqual(fromPhoneLandscape.height, 260, accuracy: 0.5)

        let fromWideLandscape = columnSize(image: bitmap(width: 1_088, height: 380), height: 260, in: portrait)
        XCTAssertEqual(fromWideLandscape.width, portrait.width, accuracy: 0.5)
        XCTAssertEqual(fromWideLandscape.height, 260, accuracy: 0.5)

        let landscape = CGSize(width: 734, height: 393)
        let fromPortrait = columnSize(image: bitmap(width: 361, height: 260), height: 260, in: landscape)
        XCTAssertEqual(fromPortrait.width, landscape.width, accuracy: 0.5)
        XCTAssertEqual(fromPortrait.height, 260, accuracy: 0.5)
    }

    // MARK: - Visits

    private func stop(_ day: Int, hour: Int, _ latitude: Double, _ label: String) -> VisitedEndpoint {
        VisitedEndpoint(date: at(5, day, hour: hour), label: label, latitude: latitude, longitude: 121)
    }

    func testAStopBetweenTwoDrivesIsOneVisit() {
        let visits = VisitedPlacesModel.visits([
            [stop(1, hour: 18, 31.2, "Office"), stop(1, hour: 19, 31.1, "Home")],
            [stop(1, hour: 8, 31.1, "Home"), stop(1, hour: 9, 31.2, "Office")]
        ])
        XCTAssertEqual(visits.map(\.label), ["Home", "Office", "Home"])
    }

    func testAGapInTheLogCountsWhereTheCarTurnedUp() {
        let visits = VisitedPlacesModel.visits([
            [stop(1, hour: 8, 31.1, "Home"), stop(1, hour: 9, 31.2, "Office")],
            [stop(3, hour: 8, 31.5, "Airport"), stop(3, hour: 9, 31.1, "Home")]
        ])
        XCTAssertEqual(visits.map(\.label), ["Home", "Office", "Airport", "Home"])
    }

    // MARK: - Chart

    func testOneMonthIsNotDrawnAsWideAsTheCardAndNotIntoTheFuture() throws {
        let domain = try XCTUnwrap(ColumnChart.domain([at(5, 1, hour: 0)], unit: .month, calendar: shanghai))
        XCTAssertEqual(domain.lowerBound, at(2025, 12, 1, hour: 0))
        XCTAssertEqual(domain.upperBound, at(6, 1, hour: 0))
        XCTAssertNil(ColumnChart.domain([], unit: .month, calendar: shanghai))
    }
}

final class MapDrawerTests: XCTestCase {
    func testTheDrawerSettlesAtTheNearestHeight() {
        func settle(_ height: CGFloat) -> DrawerDetent { .nearest(to: height, in: 800, header: 80) }
        XCTAssertEqual(settle(-200), .collapsed)
        XCTAssertEqual(settle(150), .collapsed)
        XCTAssertEqual(settle(300), .half)
        XCTAssertEqual(settle(700), .full)
        XCTAssertEqual(settle(2_000), .full)
    }

    func testHeightsStayInOrderWhenTheHeaderGrows() {
        for header in [60.0, 200, 500] {
            let heights = DrawerDetent.allCases.map { $0.height(in: 700, header: header) }
            XCTAssertEqual(heights, heights.sorted(), "Header \(header)")
            XCTAssertGreaterThanOrEqual(heights[0], header)
        }
    }

    func testFullyOpenLeavesTheMapsControlsInReach() {
        XCTAssertLessThanOrEqual(DrawerDetent.full.height(in: 800, header: 80), 740)
    }

    func testOnlyTheAutomaticMapFollowsTheAppearance() {
        XCTAssertEqual(FootprintBaseMap.automatic.scheme(following: .light), .light)
        XCTAssertEqual(FootprintBaseMap.automatic.scheme(following: .dark), .dark)
        for appearance in [ColorScheme.light, .dark] {
            XCTAssertEqual(FootprintBaseMap.night.scheme(following: appearance), .dark)
            XCTAssertEqual(FootprintBaseMap.pale.scheme(following: appearance), .light)
            XCTAssertEqual(FootprintBaseMap.satellite.scheme(following: appearance), .dark)
        }
    }
}

@MainActor
final class FootprintTests: XCTestCase {
    private var environment: AppEnvironment!
    private var transport: RoutedTransport!
    private var container: ModelContainer!
    private var profile: ServerProfile!

    private static let track = """
    {"data":{"segments":[{"points":[[31.1,121.1],[31.2,121.2]]},{"points":[[31.3,121.3]]}]},"meta":{}}
    """

    private func prepare() throws {
        container = try TestSupport.container()
        transport = RoutedTransport()
        let defaults = TestSupport.defaults()
        profile = TestSupport.profile()
        environment = AppEnvironment(
            container: container, keychain: EmptyCredentialStore(), transport: transport,
            notifications: TestSupport.notifications(sharing: defaults),
            userDefaults: defaults
        )
        environment.profiles = [profile]
        environment.selectedProfile = profile
        let vehicle = TestSupport.vehicle(1, server: profile.id)
        environment.vehicles = [vehicle]
        environment.selectedVehicle = vehicle
    }

    private func status(_ state: String) throws -> VehicleStatus {
        let json = #"{"state":"\#(state)","driving_details":{"shift_state":"\#(state == "driving" ? "D" : "P")"}}"#
        return try JSONDecoder.kilowise.decode(VehicleStatus.self, from: Data(json.utf8))
    }

    func testAPeriodIsAskedForByItsDatesAndOnlyOnce() async throws {
        try prepare()
        transport.on("/track", Self.track)
        let now = Date.now
        let range = try XCTUnwrap(InsightsPeriod.month.range(now: now))

        let footprint = await environment.footprint(for: .month, now: now)
        guard case .ready(let segments) = footprint else { return XCTFail("\(footprint)") }
        XCTAssertEqual(segments.count, 1, "A lone point draws nothing")

        let request = try XCTUnwrap(transport.requests(endingWith: "/track").first?.url)
        let items = URLComponents(url: request, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func date(_ name: String) -> Date? {
            items.first { $0.name == name }?.value.flatMap { FlexibleDateParser.date(from: $0) }
        }
        XCTAssertEqual(date("start_date"), range.lowerBound)
        XCTAssertEqual(date("end_date"), range.upperBound)

        _ = await environment.footprint(for: .month, now: now)
        XCTAssertEqual(transport.requests(endingWith: "/track").count, 1)
        _ = await environment.footprint(for: .year, now: now)
        _ = await environment.footprint(for: .pastYear, now: now)
        _ = await environment.footprint(for: .pastYear, now: now)
        let requests = transport.requests(endingWith: "/track")
        XCTAssertEqual(requests.count, 3)
        for (period, request) in zip(InsightsPeriod.allCases, requests) {
            let expected = try XCTUnwrap(period.range(now: now))
            let url = try XCTUnwrap(request.url)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
            XCTAssertEqual(value("every"), "15")
            XCTAssertEqual(value("max_points"), "24000")
            XCTAssertEqual(value("dedupe"), "true")
            XCTAssertEqual(value("start_date").flatMap { FlexibleDateParser.date(from: $0) }, expected.lowerBound)
            XCTAssertEqual(value("end_date").flatMap { FlexibleDateParser.date(from: $0) }, expected.upperBound)
        }
    }

    func testLegacyTrackRefreshesAndRollsForwardWithoutANewDrive() async throws {
        try prepare()
        let record = TrackRecord(serverID: profile.id, carID: 1, segments: [], coversUntil: nil)
        container.mainContext.insert(record)
        transport.on("/track", Self.track)
        for day in [20, 20, 21] {
            let now = at(5, day)
            _ = await environment.footprint(for: .pastYear, now: now)
            XCTAssertEqual(record.windowStart, InsightsPeriod.pastYear.range(now: now)?.lowerBound)
        }
        XCTAssertEqual(transport.requests(endingWith: "/track").count, 2)
    }

    /// The stored path has no dates on it. Showing it for thirty days would be
    /// showing years and calling them a month.
    func testOfflineAPeriodSaysSoAndPastYearStillWorks() async throws {
        try prepare()
        let segments = [[CoordinateDTO(latitude: 1, longitude: 2), CoordinateDTO(latitude: 3, longitude: 4)]]
        container.mainContext.insert(TrackRecord(serverID: profile.id, carID: 1, segments: segments, coversUntil: nil))
        transport.goOffline()

        let month = await environment.footprint(for: .month)
        XCTAssertEqual(month, .offline)
        let all = await environment.footprint(for: .pastYear)
        XCTAssertEqual(all, .ready(segments))
        XCTAssertTrue(transport.requests.allSatisfy { $0.url?.query?.contains("start_date") == true })
    }

    func testAHeldPathGoesStaleWithTheDayAndWithANewDrive() throws {
        let key = FootprintCache.Key(serverID: UUID(), carID: 1, period: .month)
        let today = try XCTUnwrap(InsightsPeriod.month.range(now: at(5, 20), calendar: shanghai))
        let tomorrow = try XCTUnwrap(InsightsPeriod.month.range(now: at(5, 21), calendar: shanghai))
        var cache = FootprintCache()
        cache.store([[]], for: key, range: today, newestDrive: at(5, 19))

        XCTAssertNotNil(cache.segments(for: key, range: today, newestDrive: at(5, 19)))
        XCTAssertNil(cache.segments(for: key, range: tomorrow, newestDrive: at(5, 19)))
        XCTAssertNil(cache.segments(for: key, range: today, newestDrive: at(5, 20)))
        XCTAssertNil(cache.segments(
            for: .init(serverID: key.serverID, carID: 2, period: .month), range: today, newestDrive: at(5, 19)
        ))
    }

    func testNothingIsSentToACarOnTheMove() throws {
        try prepare()
        environment.status = try status("online")
        XCTAssertTrue(environment.canSendToCar)
        environment.status = try status("driving")
        XCTAssertFalse(environment.canSendToCar)
    }
}
