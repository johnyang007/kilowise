import MapKit
import SwiftData
import SwiftUI
import XCTest
@testable import Kilowise

final class ActivityDetailsTests: XCTestCase {
    private func drive(_ json: String) throws -> DriveDetailDTO {
        try JSONDecoder.kilowise.decode(DriveDetailDTO.self, from: Data(json.utf8))
    }

    private func charge(_ fields: String, points: String = "") throws -> ChargeDetailDTO {
        try JSONDecoder.kilowise.decode(
            ChargeDetailDTO.self, from: Data("{\"charge_id\":1,\(fields)\"charge_details\":[\(points)]}".utf8)
        )
    }

    private func point(_ id: Int, power: Double, voltage: Double, current: Double, level: Int = 50, fast: Bool = false) -> String {
        """
        {"detail_id":\(id),"date":"2026-01-01T10:0\(id):00Z","battery_level":\(level),
         "charger_details":{"charger_power":\(power),"charger_voltage":\(voltage),"charger_actual_current":\(current)},
         "fast_charger_info":{"fast_charger_present":\(fast),"fast_charger_brand":"<invalid>","fast_charger_type":"CCS"}}
        """
    }

    func testClimbsAndDescentsAreCountedApart() throws {
        let points = [10.0, 30, 25, 45].enumerated().map {
            "{\"detail_id\":\($0.offset),\"latitude\":1,\"longitude\":1,\"elevation\":\($0.element),\"battery_level\":\(80 - $0.offset)}"
        }.joined(separator: ",")
        let figures = DriveFigures(try drive(
            "{\"drive_id\":1,\"duration_min\":30,\"odometer_details\":{\"odometer_distance\":40},\"drive_details\":[\(points)]}"
        ))
        XCTAssertEqual(figures.climbed, 40)
        XCTAssertEqual(figures.descended, 5)
        XCTAssertEqual(figures.averageSpeed, 80, "Worked out when the server gives none")
        XCTAssertEqual(figures.startLevel, 80)
        XCTAssertEqual(figures.endLevel, 77)
        XCTAssertNil(figures.outsideTemperature)
    }

    func testTilesNeverLeaveOneOnItsOwn() {
        let columns = { (count: Int, width: CGFloat) in
            TileLayout.columns(count: count, width: width, minimumWidth: 140, spacing: 8)
        }
        XCTAssertEqual(columns(4, 360), 2)
        XCTAssertEqual(columns(4, 450), 2, "Three fit, and would strand the fourth")
        XCTAssertEqual(columns(4, 700), 4)
        XCTAssertEqual(columns(6, 450), 3)
        XCTAssertEqual(columns(3, 360), 2, "Nothing better fits")
        XCTAssertEqual(columns(3, 100), 1)
        XCTAssertEqual(columns(1, 900), 1)
    }

    func testEfficiencyNeedsBothFiguresToAgree() throws {
        XCTAssertEqual(ChargeFigures(try charge("\"charge_energy_added\":45,\"charge_energy_used\":50,")).efficiency, 0.9)
        XCTAssertNil(ChargeFigures(try charge("\"charge_energy_added\":45,")).efficiency)
        XCTAssertNil(
            ChargeFigures(try charge("\"charge_energy_added\":45,\"charge_energy_used\":40,")).efficiency,
            "More reached the pack than was drawn: one of the two is wrong"
        )
    }

    func testAZeroCostIsNoCost() throws {
        let free = ChargeFigures(try charge("\"charge_energy_added\":45,\"cost\":0,"))
        XCTAssertNil(free.cost)
        XCTAssertNil(free.pricePerKWh)
        XCTAssertEqual(ChargeFigures(try charge("\"charge_energy_added\":45,\"charge_energy_used\":50,\"cost\":10,")).pricePerKWh, 0.2)
    }

    func testTheChargerIsNamedWithoutItsPlaceholders() throws {
        let figures = ChargeFigures(try charge("", points: point(0, power: 120, voltage: 390, current: 0, fast: true)))
        XCTAssertEqual(figures.charger, "CCS")
        XCTAssertEqual(figures.kind, .fast)
        XCTAssertEqual(figures.peakPower, 120)
    }

    /// The detail of a session TeslaMate took no samples of says nothing about the
    /// charger. Read as "not fast", it turned a fast charge slow once opened.
    func testADetailThatSaysNothingLeavesTheAveragePowerToDecide() throws {
        let quick = "\"charge_energy_added\":40,\"duration_min\":30,"
        let silent = try charge(quick)
        XCTAssertNil(silent.isFastCharger)
        XCTAssertEqual(silent.kind, .fast)
        XCTAssertEqual(ChargeFigures(silent).kind, .fast)
        XCTAssertEqual(ChargePreview(silent).kind, .fast)
        XCTAssertNil(ChargeFigures(try charge("", points: point(0, power: 0, voltage: 0, current: 0))).peakPower)

        let wallbox = try charge(quick, points: point(0, power: 11, voltage: 230, current: 16))
        XCTAssertEqual(wallbox.isFastCharger, false)
        XCTAssertEqual(wallbox.kind, .slow)
        XCTAssertEqual(try charge(quick, points: point(0, power: 0, voltage: 0, current: 0)).isFastCharger, false, "It was asked, and said no")
    }

    func testTheEndOfASessionIsNotDrawnAsAReading() throws {
        let detail = try charge("", points: [
            point(0, power: 7, voltage: 230, current: 32), point(1, power: 7, voltage: 231, current: 31),
            point(2, power: 0, voltage: 2, current: 0)
        ].joined(separator: ","))
        let charts = Dictionary(uniqueKeysWithValues: detail.charts().map { ($0.id, $0) })
        XCTAssertEqual(charts["voltage"]?.samples.map(\.value), [230, 231])
        XCTAssertEqual(charts["power"]?.samples.count, 3)
        let dc = try charge("", points: point(0, power: 120, voltage: 390, current: 0))
        XCTAssertEqual(dc.charts().first { $0.id == "current" }?.samples.isEmpty, true, "The AC sensor reads nothing on DC")
    }

    func testADrivesChartsAreInTheUnitsOnScreen() throws {
        let detail = try drive("""
        {"drive_id":1,"drive_details":[
        {"detail_id":1,"date":"2026-01-01T10:00:00Z","latitude":1,"longitude":1,"speed":100},
        {"detail_id":2,"date":"2026-01-01T10:01:00Z","latitude":1,"longitude":1,"speed":null}]}
        """)
        let speed = try XCTUnwrap(DriveTimeline(detail, units: .metricDefaults).series.first)
        XCTAssertEqual(speed.unit, "km/h")
        XCTAssertEqual(speed.samples.map(\.value), [100])
    }

    func testDriveTimelineSharesOneSampleAcrossTemperaturesAndRoute() throws {
        let detail = try drive("""
        {"drive_id":1,"drive_details":[
        {"detail_id":3,"date":"2026-01-01T10:01:00Z","latitude":3,"longitude":3,"climate_info":{"inside_temp":20,"outside_temp":0}},
        {"detail_id":0,"latitude":4,"longitude":4,"climate_info":{"outside_temp":99}},
        {"detail_id":1,"date":"2026-01-01T10:00:00Z","latitude":1,"longitude":1,"climate_info":{"inside_temp":15}},
        {"detail_id":2,"date":"2026-01-01T10:00:10Z","latitude":2,"longitude":2,"climate_info":{"outside_temp":-5}}]}
        """)
        let timeline = DriveTimeline(detail, units: UnitsDTO.metricDefaults.with(preference: .imperial))
        let cabin = try XCTUnwrap(timeline.series.first { $0.id == "inside" })
        let outside = try XCTUnwrap(timeline.series.first { $0.id == "outside" })
        XCTAssertEqual(cabin.unit, "°F")
        XCTAssertEqual(cabin.samples.map(\.value), [59, 68])
        XCTAssertEqual(outside.samples.map(\.value), [23, 32])
        let moment = try XCTUnwrap(timeline.moment(at: 0.2))
        XCTAssertEqual(moment.coordinate?.latitude, 2)
        XCTAssertEqual(timeline.fraction(of: moment.date), 1.0 / 6, accuracy: 0.0001)
        XCTAssertEqual(moment.reading(in: cabin)?.value, 59)
        XCTAssertEqual(moment.reading(in: cabin)?.id, 0)
        XCTAssertEqual(moment.reading(in: outside)?.value, 23)
        XCTAssertEqual(timeline.moment(at: 0)?.coordinate?.latitude, 1)
        XCTAssertEqual(timeline.moment(at: 1)?.coordinate?.latitude, 3)
    }

    func testTemperaturesUseOnlyRecentPastSamplesWithoutChangingTheAverage() throws {
        let detail = try drive("""
        {"drive_id":1,"drive_details":[
        {"detail_id":1,"date":"2026-01-01T10:00:00Z","latitude":1,"longitude":1,"speed":45,"climate_info":{"outside_temp":0}},
        {"detail_id":2,"date":"2026-01-01T10:00:30Z","latitude":2,"longitude":2},
        {"detail_id":3,"date":"2026-01-01T10:00:31Z","latitude":3,"longitude":3,"climate_info":{"inside_temp":20}},
        {"detail_id":4,"date":"2026-01-01T10:00:32Z","latitude":4,"longitude":4,"climate_info":{"outside_temp":-4}}]}
        """)
        let timeline = DriveTimeline(detail, units: .metricDefaults)
        let outside = try XCTUnwrap(timeline.series.first { $0.id == "outside" })
        let inside = try XCTUnwrap(timeline.series.first { $0.id == "inside" })
        let speed = try XCTUnwrap(timeline.series.first { $0.id == "speed" })
        XCTAssertEqual(timeline.moments[1].reading(in: outside)?.value, 0)
        XCTAssertNil(timeline.moments[1].reading(in: speed))
        XCTAssertNil(timeline.moments[1].reading(in: inside))
        XCTAssertNil(timeline.moments[2].reading(in: outside))
        XCTAssertEqual(timeline.moments[3].reading(in: inside)?.value, 20)
        XCTAssertEqual(timeline.moments[3].reading(in: outside)?.value, -4)
        XCTAssertEqual(timeline.summaries["outside"]?.average, -2)
    }

    func testDriveTimelineDoesNotInventAPositionOrDivideByZero() throws {
        let detail = try drive("""
        {"drive_id":1,"drive_details":[
        {"detail_id":1,"date":"2026-01-01T10:00:00Z","latitude":0,"longitude":0,"speed":50},
        {"detail_id":2,"date":"2026-01-01T10:00:00Z","latitude":2,"longitude":2,"speed":55}]}
        """)
        let timeline = DriveTimeline(detail, units: .metricDefaults)
        let moment = try XCTUnwrap(timeline.moment(at: 0.5))
        XCTAssertNil(moment.coordinate)
        XCTAssertEqual(timeline.fraction(of: moment.date), 0.5)
        XCTAssertEqual(moment.reading(in: try XCTUnwrap(timeline.series.first))?.value, 50)
        XCTAssertNil(DriveTimeline(try drive(#"{"drive_id":1,"drive_details":[]}"#), units: .metricDefaults).moment(at: 0))
    }

    func testDriveTimelineKeepsUndrawnSamplesSelectableAfterLoadingFullDetail() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let points = (0...600).map { index in
            DrivePointDTO(
                detailId: index, date: FlexibleDate(start.addingTimeInterval(Double(index))),
                latitude: 1, longitude: Double(index) / 100, speed: 40, power: nil, odometer: nil,
                batteryLevel: nil, elevation: nil, climateInfo: nil
            )
        }
        func timeline(_ samples: [DrivePointDTO]) -> DriveTimeline {
            let detail = DriveDetailDTO(
                driveId: 1, startDate: nil, endDate: nil, startAddress: nil, endAddress: nil,
                odometerDetails: nil, durationMin: nil, durationStr: nil, speedMax: nil, speedAvg: nil,
                energyConsumedNet: nil, consumptionNet: nil, driveDetails: samples
            )
            return DriveTimeline(detail, units: .metricDefaults)
        }
        let sampled = timeline([points[0], points[301], points[600]])
        let selected = try XCTUnwrap(sampled.moment(at: 0.5))
        let full = timeline(points)
        let speed = try XCTUnwrap(full.series.first)
        XCTAssertFalse(speed.drawn.contains { $0.date == selected.date })
        let restored = try XCTUnwrap(full.nearest(to: selected.date))
        XCTAssertEqual(restored.index, 301)
        XCTAssertEqual(restored.coordinate, selected.coordinate)
        XCTAssertEqual(restored.reading(in: speed)?.value, 40)
    }

    func testDriveTimelineReconcilesSpeedSummaryWithAuthoritativeFigures() throws {
        let detail = try drive("""
        {"drive_id":1,"speed_avg":54,"speed_max":92,"drive_details":[
        {"detail_id":1,"date":"2026-01-01T10:00:00Z","latitude":1,"longitude":1,"speed":0},
        {"detail_id":2,"date":"2026-01-01T10:01:00Z","latitude":1,"longitude":1,"speed":60},
        {"detail_id":3,"date":"2026-01-01T10:02:00Z","latitude":1,"longitude":1,"speed":0}]}
        """)
        let timeline = DriveTimeline(detail, units: .metricDefaults)
        let summary = try XCTUnwrap(timeline.summaries["speed"])
        XCTAssertEqual(summary.minimum, 0)
        XCTAssertEqual(summary.average, 54)
        XCTAssertEqual(summary.maximum, 92)
    }

    func testDriveScrubLocksDirectionAndClampsToRouteEndpoints() {
        var slide = DriveTimeline.Drag()
        slide.move(by: CGSize(width: 15, height: 3), fraction: 0.25)
        XCTAssertEqual(slide.fraction, 0.25)
        slide.move(by: CGSize(width: 2, height: 12), fraction: 0.5)
        XCTAssertEqual(slide.fraction, 0.5)
        slide.move(by: CGSize(width: 90, height: 5), fraction: 1.2)
        XCTAssertEqual(slide.fraction, 1)
        slide.move(by: CGSize(width: -100, height: 3), fraction: -0.1)
        XCTAssertEqual(slide.fraction, 0)

        var scroll = DriveTimeline.Drag()
        scroll.move(by: CGSize(width: 3, height: 14), fraction: 0.5)
        scroll.move(by: CGSize(width: 50, height: 30), fraction: 0.9)
        XCTAssertNil(scroll.fraction)
    }

    // MARK: - Kept on the session

    @MainActor
    func testReadingADetailRecordsWhatTheListCannotKnow() async throws {
        let container = try ModelContainer(
            for: ChargeRecord.self, DetailCacheRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let server = UUID()
        let summary = #"{"charge_id":1,"start_date":"2026-01-01T10:00:00Z","charge_energy_added":5,"duration_min":60}"#
        let record = ChargeRecord(
            serverID: server, carID: 1,
            dto: try JSONDecoder.kilowise.decode(ChargeSummaryDTO.self, from: Data(summary.utf8))
        )
        context.insert(record)
        XCTAssertEqual(ChargeEntry(record).kind, .slow)

        let detail = try charge("\"end_date\":\"2026-01-01T11:00:00Z\",", points: point(0, power: 130, voltage: 390, current: 0, fast: true))
        context.insert(DetailCacheRecord(
            key: record.cacheKey, serverID: server, carID: 1, kind: "charge", backendID: 1,
            payload: try LocalProtobuf.encode(detail), completed: true
        ))
        _ = try await ChargeRepository(context: context).detail(
            client: KilowiseServerClient(baseURL: URL(string: "https://example.com")!, authentication: .none), serverID: server, carID: 1, chargeID: 1
        )
        XCTAssertEqual(record.peakPower, 130)
        XCTAssertEqual(ChargeEntry(record).kind, .fast)
    }

    @MainActor
    func testADetailThatSaysNothingIsNotKeptAsAnAnswer() async throws {
        let container = try TestSupport.container()
        let context = container.mainContext
        let server = UUID()
        let summary = #"{"charge_id":1,"start_date":"2026-01-01T10:00:00Z","charge_energy_added":40,"duration_min":30}"#
        let record = ChargeRecord(
            serverID: server, carID: 1,
            dto: try JSONDecoder.kilowise.decode(ChargeSummaryDTO.self, from: Data(summary.utf8))
        )
        context.insert(record)
        context.insert(DetailCacheRecord(
            key: record.cacheKey, serverID: server, carID: 1, kind: "charge", backendID: 1,
            payload: try LocalProtobuf.encode(try charge("\"end_date\":\"2026-01-01T10:30:00Z\",")), completed: true
        ))
        _ = try await ChargeRepository(context: context).detail(
            client: KilowiseServerClient(baseURL: TestSupport.baseURL, authentication: .none), serverID: server, carID: 1, chargeID: 1
        )
        XCTAssertNil(record.isFastCharger)
        XCTAssertEqual(ChargeEntry(record).kind, .fast)
    }

    // MARK: - The shared card

    private let card = SummaryCardContent(
        id: "x", title: "A/B Street → Office", subtitle: "Aurora",
        figures: [.init(label: "Distance", value: "12 km")],
        picture: .route([.init(latitude: 31, longitude: 121), .init(latitude: 31.1, longitude: 121.2)])
    )

    func testTheWordsBesideTheCardSayWhatItShows() {
        XCTAssertEqual(card.text, "A/B Street → Office\nAurora\nDistance: 12 km")
        XCTAssertEqual(ShareArtifact(image: nil, text: "", title: card.title).fileName, "kilowise-a-b-street-office.png")
    }

    @MainActor
    func testTheCardRendersWithAndWithoutItsMap() throws {
        let plain = try XCTUnwrap(SummaryCardShareSheet.render(card, map: nil, colorScheme: .dark, locale: .init(identifier: "en")))
        XCTAssertEqual(plain.size.width, SummaryCard.width)
        XCTAssertGreaterThan(plain.size.height, SummaryCard.pictureHeight)
        let map = UIGraphicsImageRenderer(size: .init(width: 360, height: 200)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(.init(x: 0, y: 0, width: 360, height: 200))
        }
        let mapped = try XCTUnwrap(SummaryCardShareSheet.render(card, map: map, colorScheme: .dark, locale: .init(identifier: "en")))
        XCTAssertEqual(mapped.size, plain.size)
        XCTAssertNotEqual(mapped.pngData(), plain.pngData(), "The map is in the picture")
    }

    func testATraceKeepsTheRoutesProportionsAndStaysInside() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 100)
        let points = RouteTrace.points([.init(latitude: 0, longitude: 0), .init(latitude: 1, longitude: 1)], in: rect)
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[1].x - points[0].x, points[0].y - points[1].y, accuracy: 0.1, "North is up, and a square stays square")
        XCTAssertTrue(points.allSatisfy { rect.insetBy(dx: -0.01, dy: -0.01).contains($0) })
        XCTAssertTrue(RouteTrace.points([.init(latitude: 1, longitude: 1), .init(latitude: 1, longitude: 1)], in: rect).isEmpty)
    }

    func testDriveDetailLayoutAdaptsBetweenHalfAndFullScreenSheets() {
        let fullPro = DriveDetailLayout.visibleHeight(
            containerHeight: 696, globalMinY: 122, windowHeight: 852, bottomSafeArea: 34, isMediumSheet: false
        )
        let halfShrunkBounds = DriveDetailLayout.visibleHeight(
            containerHeight: 340, globalMinY: 478, windowHeight: 852, bottomSafeArea: 34, isMediumSheet: true
        )
        let halfFixedBoundsWindowSpace = DriveDetailLayout.visibleHeight(
            containerHeight: 696, globalMinY: 478, windowHeight: 852, bottomSafeArea: 34, isMediumSheet: true
        )
        let halfFixedBoundsSheetLocal = DriveDetailLayout.visibleHeight(
            containerHeight: 696, globalMinY: 56, windowHeight: 852, bottomSafeArea: 34, isMediumSheet: true
        )
        let halfSlideIn = DriveDetailLayout.visibleHeight(
            containerHeight: 696, globalMinY: 852, windowHeight: 852, bottomSafeArea: 34, isMediumSheet: true
        )

        XCTAssertEqual(fullPro, 696, accuracy: 0.5)
        XCTAssertEqual(halfShrunkBounds, 340, accuracy: 0.5, "Never double-shrinks when UIKit already resized the sheet")
        XCTAssertEqual(halfFixedBoundsWindowSpace, 340, accuracy: 0.5, "Clips fixed-bounds sheets to on-screen height")
        XCTAssertEqual(halfFixedBoundsSheetLocal, 348, accuracy: 0.5, "Falls back to half height for sheet-local coordinates")
        XCTAssertEqual(halfSlideIn, 348, accuracy: 0.5, "Does not collapse while sliding in from off-screen")

        let fullMapHeight = DriveDetailLayout.mapHeight(visibleHeight: fullPro)
        let halfMapHeight = DriveDetailLayout.mapHeight(visibleHeight: halfShrunkBounds)
        XCTAssertEqual(fullMapHeight, 237, accuracy: 1)
        XCTAssertEqual(halfMapHeight, 120, accuracy: 1)
        XCTAssertGreaterThan(fullMapHeight, halfMapHeight * 1.8)

        let proMaxFull = DriveDetailLayout.mapHeight(visibleHeight: 785)
        let proMaxHalf = DriveDetailLayout.mapHeight(visibleHeight: 380)
        XCTAssertGreaterThan(proMaxFull, proMaxHalf * 2.0)

        let embeddedWide = DriveDetailLayout.mapHeight(
            visibleHeight: DriveDetailLayout.visibleHeight(
                containerHeight: 1200, globalMinY: 0, windowHeight: 0, bottomSafeArea: 0, isMediumSheet: false
            )
        )
        XCTAssertEqual(embeddedWide, 340, accuracy: 0.5)
        XCTAssertEqual(DriveDetailLayout.mapHeight(visibleHeight: 200), 84, accuracy: 0.5)
    }

    func testDriveDetailLayoutBoundingRectAndEdgePadding() throws {
        XCTAssertNil(DriveDetailLayout.boundingMapRect(for: []))
        let single = try XCTUnwrap(DriveDetailLayout.boundingMapRect(for: [CLLocationCoordinate2D(latitude: 37.38, longitude: -122.08)]))
        XCTAssertGreaterThan(single.size.width, 0)
        XCTAssertGreaterThan(single.size.height, 0)

        let start = CLLocationCoordinate2D(latitude: 37.39, longitude: -122.09)
        let end = CLLocationCoordinate2D(latitude: 37.34, longitude: -122.02)
        let rect = try XCTUnwrap(DriveDetailLayout.boundingMapRect(for: [start, end]))
        // Allow 1-ULP floating-point tolerance around tight Mercator bounds
        // (`MKMapPoint` values sit near 1e8, where `center ± span/2` can round by ~2e-8).
        let startPoint = MKMapPoint(start)
        let endPoint = MKMapPoint(end)
        let covered = rect.insetBy(dx: -1e-3, dy: -1e-3)
        XCTAssertTrue(covered.contains(startPoint))
        XCTAssertTrue(covered.contains(endPoint))
        XCTAssertEqual(rect.size.width, abs(endPoint.x - startPoint.x), accuracy: 1e-3)
        XCTAssertEqual(rect.size.height, abs(endPoint.y - startPoint.y), accuracy: 1e-3)

        for size in [CGSize(width: 353, height: 120), CGSize(width: 353, height: 237), CGSize(width: 100, height: 60)] {
            let padding = DriveDetailLayout.mapEdgePadding(for: size)
            XCTAssertGreaterThan(size.width - padding.left - padding.right, 0)
            XCTAssertGreaterThan(size.height - padding.top - padding.bottom, 0)
            XCTAssertGreaterThanOrEqual(padding.bottom, padding.top)
        }
    }

    @MainActor
    func testRouteMapCanvasRescalesRouteAndCursorWhenMapFrameResizes() throws {
        let map = FittingRouteMapView(frame: CGRect(x: 0, y: 0, width: 353, height: 120))
        map.register(RouteMapCanvas.EndpointView.self, forAnnotationViewWithReuseIdentifier: RouteMapCanvas.EndpointView.reuseID)
        let coordinator = RouteMapCanvas.Coordinator()
        coordinator.attach(to: map)

        let route = [
            CoordinateDTO(latitude: 37.390, longitude: -122.090),
            CoordinateDTO(latitude: 37.365, longitude: -122.055),
            CoordinateDTO(latitude: 37.340, longitude: -122.020)
        ]
        coordinator.update(
            route: route, startTitle: "Start", endTitle: "End",
            selectedCoordinate: route[1], isDark: false, reduceMotion: true, on: map
        )
        map.layoutSubviews()

        XCTAssertEqual(map.overlays.count, 2)
        XCTAssertEqual(map.annotations.count, 2)
        XCTAssertFalse(coordinator.cursorView.isHidden)
        let initialOverlay = try XCTUnwrap(map.overlays.first as? MKPolyline)

        func projectedSpan() -> (span: CGFloat, start: CGPoint, end: CGPoint) {
            let start = map.convert(route[0].mapCoordinate, toPointTo: map)
            let end = map.convert(route[2].mapCoordinate, toPointTo: map)
            return (hypot(end.x - start.x, end.y - start.y), start, end)
        }

        let half = projectedSpan()
        XCTAssertTrue(map.bounds.contains(half.start), "Start endpoint fits inside half-screen map")
        XCTAssertTrue(map.bounds.contains(half.end), "End endpoint fits inside half-screen map")
        let halfMid = map.convert(route[1].mapCoordinate, toPointTo: map)
        XCTAssertEqual(coordinator.cursorView.center.x, halfMid.x, accuracy: 1)
        XCTAssertEqual(coordinator.cursorView.center.y, halfMid.y, accuracy: 1)

        // Expanding the sheet to full screen grows the map and scales the drawn route up.
        map.frame = CGRect(x: 0, y: 0, width: 353, height: 240)
        map.layoutSubviews()
        let full = projectedSpan()
        XCTAssertTrue(map.bounds.contains(full.start), "Start endpoint fits inside full-screen map")
        XCTAssertTrue(map.bounds.contains(full.end), "End endpoint fits inside full-screen map")
        XCTAssertGreaterThan(full.span, half.span * 1.6, "Route grows when the map expands to full screen")
        let fullMid = map.convert(route[1].mapCoordinate, toPointTo: map)
        XCTAssertEqual(coordinator.cursorView.center.x, fullMid.x, accuracy: 1)
        XCTAssertEqual(coordinator.cursorView.center.y, fullMid.y, accuracy: 1)

        // Shrinking back to half screen refits the route inside the smaller map without clipping.
        map.frame = CGRect(x: 0, y: 0, width: 353, height: 120)
        map.layoutSubviews()
        let shrunk = projectedSpan()
        XCTAssertTrue(map.bounds.contains(shrunk.start), "Start endpoint is not clipped after shrinking back")
        XCTAssertTrue(map.bounds.contains(shrunk.end), "End endpoint is not clipped after shrinking back")
        XCTAssertLessThan(shrunk.span, full.span * 0.7, "Route shrinks back when returning to half screen")

        // Moving the scrub cursor on the same route reuses existing polyline overlays.
        coordinator.update(
            route: route, startTitle: "Start", endTitle: "End",
            selectedCoordinate: route[2], isDark: false, reduceMotion: true, on: map
        )
        XCTAssertTrue(initialOverlay === map.overlays.first as? MKPolyline)
        let movedEnd = map.convert(route[2].mapCoordinate, toPointTo: map)
        XCTAssertEqual(coordinator.cursorView.center.x, movedEnd.x, accuracy: 1)
        XCTAssertEqual(coordinator.cursorView.center.y, movedEnd.y, accuracy: 1)
    }
}
